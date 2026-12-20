package de.agroaktiv.kinderzeit;

import android.annotation.SuppressLint;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.pm.PackageInstaller;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.content.pm.ServiceInfo;
import android.location.Location;
import android.location.LocationListener;
import android.location.LocationManager;
import android.net.Uri;
import android.os.BatteryManager;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.IBinder;
import android.os.Looper;
import android.os.PowerManager;
import android.util.Log;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.util.HashSet;
import java.util.List;
import java.util.Set;

/** Läuft dauerhaft: misst die Bildschirmzeit, sperrt/entsperrt, meldet Standort und holt alle 60 s die Freigaben. */
public class Waechter extends Service {
    static final String TAG = "Kinderzeit";
    static final String KANAL_DAUER = "waechter", KANAL_HINWEIS = "hinweise";
    static final long TAKT_MS = 60_000, ORT_MS = 5 * 60_000, STATUS_MS = 15 * 60_000;

    private Handler h;
    private Ablage a;
    private LocationManager lm;
    private Location letzterOrt;
    private long letzteOrtMeldung, letzterStatus, letzteAppliste;
    private String letzterStatusText = "";

    static void starten(Context c) {
        try { c.startForegroundService(new Intent(c, Waechter.class)); } catch (Exception e) { Log.w(TAG, "start: " + e); }
    }

    @Override public IBinder onBind(Intent i) { return null; }

    @Override
    public void onCreate() {
        super.onCreate();
        a = new Ablage(this);
        kanaele();
        Notification n = new Notification.Builder(this, KANAL_DAUER)
                .setSmallIcon(R.drawable.symbol).setContentTitle("Kinderzeit ist aktiv")
                .setContentIntent(PendingIntent.getActivity(this, 0, new Intent(this, Hauptansicht.class), PendingIntent.FLAG_IMMUTABLE))
                .setOngoing(true).build();
        if (android.os.Build.VERSION.SDK_INT >= 29) startForeground(1, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION);
        else startForeground(1, n);
        HandlerThread t = new HandlerThread("waechter");
        t.start();
        h = new Handler(t.getLooper());
        Regeln.anwenden(this);
        ortungStarten();
        IntentFilter f = new IntentFilter();
        f.addAction(Intent.ACTION_PACKAGE_ADDED);
        f.addAction(Intent.ACTION_PACKAGE_REMOVED);
        f.addDataScheme("package");
        registerReceiver(paketEmpfaenger, f);
        h.post(takt);
    }

    @Override public int onStartCommand(Intent i, int flags, int id) {
        if (i != null && i.getBooleanExtra("sofort", false) && h != null) h.post(this::einmal);
        return START_STICKY;
    }

    private final Runnable takt = new Runnable() {
        @Override public void run() {
            try { einmal(); } catch (Exception e) { Log.w(TAG, "takt: " + e); }
            h.postDelayed(this, TAKT_MS);
        }
    };

    /** Ein Durchgang: Freigaben holen, Zeit messen, Sperre anpassen, melden. */
    private void einmal() {
        PowerManager.WakeLock wl = ((PowerManager) getSystemService(POWER_SERVICE)).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "kz:takt");
        wl.acquire(30_000);
        try {
            long jetzt = System.currentTimeMillis();
            // 1) Konfiguration holen (die Antwort auf jede Meldung bringt sie mit)
            boolean statusFaellig = jetzt - letzterStatus > STATUS_MS;
            if (!statusFaellig) Server.senden(this, Server.meldung("kz_takt"));

            // 2) Zeit messen
            Set<String> ausn = a.ausnahmen();
            Set<String> begrenzt = Regeln.begrenzte(this, ausn);
            boolean zugriff = Regeln.nutzungszugriff(this);
            int minuten = zugriff ? Nutzung.minutenHeute(this, begrenzt) : 0;
            a.zahl("minuten_heute", minuten);
            a.text("minuten_tag", Ablage.heute());
            for (int s = 15; s <= Math.min(minuten, 960); s += 15) {
                if (!a.stufeGemeldet(s)) {
                    JSONObject m = Server.meldung("kz_nutzung");
                    m.put("minuten", s);
                    if (Server.senden(this, m)) a.stufeMerken(s);
                }
            }

            // 3) Limit prüfen
            int limit = a.limitHeute();
            JSONObject k = a.konfig();
            boolean limitErreicht = limit > 0 && minuten >= limit;
            String tag = Ablage.heute();
            if (limit > 0 && minuten >= limit - 10 && minuten < limit && !a.merker("warn_" + tag + "_" + limit)) {
                a.merker("warn_" + tag + "_" + limit, true);
                hinweis(2, "Noch 10 Minuten", "Deine Bildschirmzeit für heute ist gleich aufgebraucht.");
                JSONObject m = Server.meldung("kz_limit"); m.put("event", "warnung"); m.put("minuten", limit);
                Server.senden(this, m);
            }
            if (limitErreicht && !a.merker("limit_" + tag + "_" + limit)) {
                a.merker("limit_" + tag + "_" + limit, true);
                hinweis(2, "Bildschirmzeit aufgebraucht", "Für heute ist Schluss. Telefon und Nachrichten gehen weiter.");
                JSONObject m = Server.meldung("kz_limit"); m.put("event", "limit"); m.put("minuten", limit);
                Server.senden(this, m);
            }

            // 4) Sperre: Server (Ruhezeit/von Hand) oder Limit oder Nutzungszugriff fehlt
            boolean serverSperre = k.optBoolean("sperre", false);
            boolean sperre = serverSperre || limitErreicht || (!zugriff && a.merker("zugriff_war_da"));
            if (zugriff) a.merker("zugriff_war_da", true);
            int anzahl = Regeln.sperren(this, sperre, ausn);
            a.merker("gesperrt", sperre);

            // 5) Wünsche: freigegebene Apps installierbar machen, Läden sonst ausblenden
            wuenscheBearbeiten();

            // 6) Selbst-Update
            aktualisieren(k);

            // 7) Standort alle 5 Minuten, Status alle 15 Minuten oder bei Änderung
            if (jetzt - letzteOrtMeldung > ORT_MS) ortMelden();
            String st = zugriff + "|" + sperre + "|" + Regeln.standortAn(this) + "|" + begrenzt.size() + "|" + ausn.size();
            if (statusFaellig || !st.equals(letzterStatusText)) {
                statusSenden(zugriff, sperre, begrenzt.size(), ausn.size());
                letzterStatus = jetzt;
                letzterStatusText = st;
            }
            if (jetzt - letzteAppliste > 6 * 3600_000L) { applisteSenden(); letzteAppliste = jetzt; }
            Log.i(TAG, "heute " + minuten + " min, Limit " + limit + ", Sperre " + sperre + " (" + anzahl + " Apps)");
        } catch (Exception e) {
            Log.w(TAG, "einmal: " + e);
        } finally {
            wl.release();
        }
    }

    private void statusSenden(boolean zugriff, boolean sperre, int begrenzt, int ausn) throws Exception {
        JSONObject m = Server.meldung("kz_status");
        String v = getPackageManager().getPackageInfo(getPackageName(), 0).versionName;
        long vc = getPackageManager().getPackageInfo(getPackageName(), 0).getLongVersionCode();
        m.put("version", v + " (" + vc + ")");
        m.put("ortung", Regeln.standortAn(this) ? "immer" : "aus");
        m.put("bildschirmzeit", zugriff ? "erlaubt" : "offen");
        m.put("auswahl", begrenzt);
        m.put("erlaubt", ausn);
        m.put("hinweise", ((NotificationManager) getSystemService(NOTIFICATION_SERVICE)).areNotificationsEnabled() ? "an" : "aus");
        m.put("gesperrt", sperre);
        m.put("sperre_server", a.konfig().optBoolean("sperre", false));
        m.put("inhaber", Regeln.istInhaber(this));
        m.put("modell", android.os.Build.MANUFACTURER + " " + android.os.Build.MODEL);
        m.put("android", android.os.Build.VERSION.RELEASE);
        Intent b = registerReceiver(null, new IntentFilter(Intent.ACTION_BATTERY_CHANGED));
        if (b != null) m.put("akku", b.getIntExtra(BatteryManager.EXTRA_LEVEL, -1));
        Server.senden(this, m);
    }

    /** Liste der Apps an den Server, damit in AgroAktiv „immer erlaubt“ ausgewählt werden kann. */
    private void applisteSenden() throws Exception {
        JSONArray l = new JSONArray();
        PackageManager pm = getPackageManager();
        Set<String> gesehen = new HashSet<>();
        for (ResolveInfo r : Regeln.startbare(this)) {
            String p = r.activityInfo.packageName;
            if (!gesehen.add(p) || p.equals(getPackageName())) continue;
            JSONObject o = new JSONObject();
            o.put("id", p);
            o.put("name", String.valueOf(r.loadLabel(pm)));
            o.put("system", Regeln.istSystemApp(this, p));
            l.put(o);
        }
        for (String laden : Regeln.LAEDEN) gesehen.remove(laden);
        JSONObject m = Server.meldung("kz_apps");
        m.put("apps", l);
        Server.senden(this, m);
    }

    // ---------------------------------------------------------------- Wünsche / Installation
    private void wuenscheBearbeiten() {
        List<String> frei = a.freigegebeneInstallationen();
        boolean offen = false;
        for (String p : frei) {
            if (!installiert(p)) {
                offen = true;
                if (!a.merker("hinweis_inst_" + p)) {
                    a.merker("hinweis_inst_" + p, true);
                    Intent i = new Intent(Intent.ACTION_VIEW, Uri.parse("market://details?id=" + p)).setPackage("com.android.vending")
                            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                    hinweisMitZiel(100 + Math.abs(p.hashCode() % 1000), "App freigegeben", "Tippe hier, um sie zu installieren.", i);
                }
            } else if (!a.merker("gemeldet_inst_" + p)) {
                try {
                    JSONObject m = Server.meldung("kz_installiert"); m.put("paket", p);
                    if (Server.senden(this, m)) a.merker("gemeldet_inst_" + p, true);
                } catch (Exception ignored) { }
            }
        }
        Regeln.laedenAusblenden(this, !offen);
    }

    private boolean installiert(String p) {
        try { getPackageManager().getPackageInfo(p, 0); return true; } catch (Exception e) { return false; }
    }

    /** Neu installierte Apps, die nicht freigegeben sind, werden wieder entfernt. */
    private final BroadcastReceiver paketEmpfaenger = new BroadcastReceiver() {
        @Override public void onReceive(Context c, Intent i) {
            Uri d = i.getData();
            if (d == null) return;
            String p = d.getSchemeSpecificPart();
            if (Intent.ACTION_PACKAGE_ADDED.equals(i.getAction()) && !i.getBooleanExtra(Intent.EXTRA_REPLACING, false)) {
                if (!a.freigegebeneInstallationen().contains(p) && !Regeln.istSystemApp(c, p) && !p.equals(getPackageName())) {
                    entfernen(p);
                    try { JSONObject m = Server.meldung("kz_fehler"); m.put("text", "Nicht freigegebene App entfernt: " + p);
                          h.post(() -> Server.senden(c, m)); } catch (Exception ignored) { }
                }
            }
            letzteAppliste = 0;   // Liste beim nächsten Takt neu schicken
        }
    };

    private void entfernen(String p) {
        try {
            PackageInstaller pi = getPackageManager().getPackageInstaller();
            Intent cb = new Intent(this, Installation.class);
            pi.uninstall(p, PendingIntent.getBroadcast(this, 2, cb, PendingIntent.FLAG_MUTABLE | PendingIntent.FLAG_UPDATE_CURRENT).getIntentSender());
        } catch (Exception e) { Log.w(TAG, "entfernen: " + e); }
    }

    // ---------------------------------------------------------------- Selbst-Update
    private void aktualisieren(JSONObject k) {
        JSONObject apk = k.optJSONObject("apk");
        if (apk == null) return;
        try {
            long neu = apk.optLong("version_code", 0);
            long ist = getPackageManager().getPackageInfo(getPackageName(), 0).getLongVersionCode();
            if (neu <= ist || a.zahl("update_versucht") == neu) return;
            a.zahl("update_versucht", neu);
            File f = new File(getCacheDir(), "update.apk");
            HttpURLConnection hc = (HttpURLConnection) new URL(apk.getString("url")).openConnection();
            try (InputStream in = hc.getInputStream(); OutputStream out = new FileOutputStream(f)) {
                byte[] buf = new byte[65536]; int n;
                while ((n = in.read(buf)) > 0) out.write(buf, 0, n);
            }
            // Installationssperre kurz lösen (wird nach dem Neustart der App in Regeln.anwenden wieder gesetzt)
            try {
                Regeln.dpm(this).clearUserRestriction(Regeln.admin(this), android.os.UserManager.DISALLOW_INSTALL_UNKNOWN_SOURCES);
                Regeln.dpm(this).clearUserRestriction(Regeln.admin(this), android.os.UserManager.DISALLOW_INSTALL_UNKNOWN_SOURCES_GLOBALLY);
            } catch (Exception ignored) { }
            PackageInstaller pi = getPackageManager().getPackageInstaller();
            PackageInstaller.SessionParams sp = new PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL);
            sp.setAppPackageName(getPackageName());
            int id = pi.createSession(sp);
            try (PackageInstaller.Session s = pi.openSession(id);
                 OutputStream o = s.openWrite("kinderzeit.apk", 0, f.length());
                 InputStream in = new FileInputStream(f)) {
                byte[] buf = new byte[65536]; int n;
                while ((n = in.read(buf)) > 0) o.write(buf, 0, n);
                s.fsync(o);
                o.close();
                s.commit(PendingIntent.getBroadcast(this, 1, new Intent(this, Installation.class),
                        PendingIntent.FLAG_MUTABLE | PendingIntent.FLAG_UPDATE_CURRENT).getIntentSender());
            }
        } catch (Exception e) { Log.w(TAG, "update: " + e); }
    }

    // ---------------------------------------------------------------- Standort
    @SuppressLint("MissingPermission")
    private void ortungStarten() {
        if (!Regeln.standortAn(this)) return;
        lm = (LocationManager) getSystemService(LOCATION_SERVICE);
        LocationListener l = loc -> {
            if (letzterOrt == null || loc.getTime() >= letzterOrt.getTime()) letzterOrt = loc;
        };
        Looper lp = h.getLooper();
        try { lm.requestLocationUpdates(LocationManager.NETWORK_PROVIDER, ORT_MS, 50, l, lp); } catch (Exception ignored) { }
        try { lm.requestLocationUpdates(LocationManager.GPS_PROVIDER, ORT_MS, 50, l, lp); } catch (Exception ignored) { }
        try { lm.requestLocationUpdates(LocationManager.PASSIVE_PROVIDER, 60_000, 0, l, lp); } catch (Exception ignored) { }
    }

    @SuppressLint("MissingPermission")
    private void ortMelden() {
        if (!Regeln.standortAn(this)) return;
        if (lm == null) ortungStarten();
        Location l = letzterOrt;
        try {
            for (String p : new String[]{LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER}) {
                Location x = lm.getLastKnownLocation(p);
                if (x != null && (l == null || x.getTime() > l.getTime())) l = x;
            }
        } catch (Exception ignored) { }
        if (l == null) return;
        try {
            JSONObject m = Server.meldung("location");
            m.put("lat", l.getLatitude());
            m.put("lon", l.getLongitude());
            m.put("acc", (int) l.getAccuracy());
            m.put("vel", (int) (l.getSpeed() * 3.6));
            m.put("tst", l.getTime() / 1000);
            Intent b = registerReceiver(null, new IntentFilter(Intent.ACTION_BATTERY_CHANGED));
            if (b != null) m.put("batt", b.getIntExtra(BatteryManager.EXTRA_LEVEL, -1));
            if (Server.senden(this, m)) letzteOrtMeldung = System.currentTimeMillis();
        } catch (Exception ignored) { }
    }

    // ---------------------------------------------------------------- Hinweise
    private void kanaele() {
        NotificationManager nm = (NotificationManager) getSystemService(NOTIFICATION_SERVICE);
        nm.createNotificationChannel(new NotificationChannel(KANAL_DAUER, "Kinderzeit läuft", NotificationManager.IMPORTANCE_MIN));
        nm.createNotificationChannel(new NotificationChannel(KANAL_HINWEIS, "Hinweise", NotificationManager.IMPORTANCE_HIGH));
    }

    private void hinweis(int id, String titel, String text) {
        hinweisMitZiel(id, titel, text, new Intent(this, Hauptansicht.class));
    }

    private void hinweisMitZiel(int id, String titel, String text, Intent ziel) {
        Notification n = new Notification.Builder(this, KANAL_HINWEIS).setSmallIcon(R.drawable.symbol)
                .setContentTitle(titel).setContentText(text).setAutoCancel(true)
                .setContentIntent(PendingIntent.getActivity(this, id, ziel, PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT))
                .build();
        ((NotificationManager) getSystemService(NOTIFICATION_SERVICE)).notify(id, n);
    }
}
