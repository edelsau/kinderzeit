package de.agroaktiv.kinderzeit;

import android.Manifest;
import android.app.AppOpsManager;
import android.app.admin.DevicePolicyManager;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.os.Build;
import android.os.Process;
import android.os.UserManager;
import android.telecom.TelecomManager;
import android.provider.Telephony;
import android.util.Log;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashSet;
import java.util.List;
import java.util.Set;

/** Alles, was Kinderzeit als Geräte-Inhaber (Device Owner) am Handy festlegt. */
final class Regeln {
    private static final String TAG = "Kinderzeit";

    /** App-Läden: normal ausgeblendet, nur für freigegebene Wünsche kurz sichtbar. */
    static final List<String> LAEDEN = Arrays.asList("com.android.vending", "com.sec.android.app.samsungapps");

    /** Werden nie gesperrt (System, Notruf, Einstellungen). */
    static final Set<String> NIE_SPERREN = new HashSet<>(Arrays.asList(
            "com.android.settings", "com.android.systemui", "com.android.phone", "com.android.server.telecom",
            "com.samsung.android.dialer", "com.google.android.dialer", "com.android.dialer",
            "com.samsung.android.messaging", "com.google.android.apps.messaging", "com.android.mms",
            "com.samsung.android.contacts", "com.android.contacts", "com.google.android.contacts",
            "com.sec.android.app.clockpackage", "com.google.android.deskclock",
            "com.android.emergency", "com.samsung.android.emergency", "com.google.android.permissioncontroller",
            "com.android.permissioncontroller", "com.google.android.packageinstaller", "com.android.packageinstaller"));

    static DevicePolicyManager dpm(Context c) { return (DevicePolicyManager) c.getSystemService(Context.DEVICE_POLICY_SERVICE); }
    static ComponentName admin(Context c) { return new ComponentName(c, Admin.class); }
    static boolean istInhaber(Context c) { return dpm(c).isDeviceOwnerApp(c.getPackageName()); }

    /** Grundregeln einmal (und nach jedem Start erneut) setzen. */
    static void anwenden(Context c) {
        if (!istInhaber(c)) { Log.w(TAG, "nicht Geräte-Inhaber"); return; }
        DevicePolicyManager d = dpm(c);
        ComponentName a = admin(c);
        String[] verbote = {
                UserManager.DISALLOW_FACTORY_RESET, UserManager.DISALLOW_SAFE_BOOT, UserManager.DISALLOW_ADD_USER,
                UserManager.DISALLOW_DEBUGGING_FEATURES, UserManager.DISALLOW_INSTALL_UNKNOWN_SOURCES,
                UserManager.DISALLOW_INSTALL_UNKNOWN_SOURCES_GLOBALLY, UserManager.DISALLOW_CONFIG_DATE_TIME,
                UserManager.DISALLOW_CONFIG_LOCATION, UserManager.DISALLOW_APPS_CONTROL,
                UserManager.DISALLOW_CONFIG_PRIVATE_DNS, UserManager.DISALLOW_MODIFY_ACCOUNTS,
                UserManager.DISALLOW_REMOVE_USER, UserManager.DISALLOW_USER_SWITCH,
                UserManager.DISALLOW_CONFIG_VPN};
        for (String v : verbote) {
            try { d.addUserRestriction(a, v); } catch (Exception e) { Log.w(TAG, v + ": " + e); }
        }
        try { d.setUninstallBlocked(a, c.getPackageName(), true); } catch (Exception ignored) { }
        String[] rechte = {Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION,
                Manifest.permission.ACCESS_BACKGROUND_LOCATION, Manifest.permission.POST_NOTIFICATIONS};
        for (String r : rechte) {
            try { d.setPermissionGrantState(a, c.getPackageName(), r, DevicePolicyManager.PERMISSION_GRANT_STATE_GRANTED); }
            catch (Exception e) { Log.w(TAG, r + ": " + e); }
        }
        if (Build.VERSION.SDK_INT >= 30) {
            try { d.setLocationEnabled(a, true); } catch (Exception ignored) { }
        }
        // Nutzungszugriff selbst erteilen (bei Geräte-Inhabern über AppOps möglich; sonst einmal von Hand)
        laedenAusblenden(c, true);
    }

    static void laedenAusblenden(Context c, boolean aus) {
        if (!istInhaber(c)) return;
        for (String p : LAEDEN) {
            try { dpm(c).setApplicationHidden(admin(c), p, aus); } catch (Exception ignored) { }
        }
    }

    static boolean nutzungszugriff(Context c) {
        AppOpsManager ao = (AppOpsManager) c.getSystemService(Context.APP_OPS_SERVICE);
        int m = ao.unsafeCheckOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), c.getPackageName());
        return m == AppOpsManager.MODE_ALLOWED;
    }

    static boolean standortAn(Context c) {
        return c.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
                && c.checkSelfPermission(Manifest.permission.ACCESS_BACKGROUND_LOCATION) == PackageManager.PERMISSION_GRANTED;
    }

    /** Apps mit Startsymbol (das, was ein Kind öffnen kann). */
    static List<ResolveInfo> startbare(Context c) {
        Intent i = new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER);
        return c.getPackageManager().queryIntentActivities(i, PackageManager.MATCH_ALL);
    }

    /** Pakete, die nie gesperrt werden dürfen: eigene App, Startbildschirm, Telefon, SMS, Grundliste. */
    static Set<String> geschuetzt(Context c) {
        Set<String> s = new HashSet<>(NIE_SPERREN);
        s.add(c.getPackageName());
        Intent home = new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME);
        for (ResolveInfo r : c.getPackageManager().queryIntentActivities(home, 0)) s.add(r.activityInfo.packageName);
        try {
            TelecomManager t = (TelecomManager) c.getSystemService(Context.TELECOM_SERVICE);
            if (t.getDefaultDialerPackage() != null) s.add(t.getDefaultDialerPackage());
        } catch (Exception ignored) { }
        String sms = Telephony.Sms.getDefaultSmsPackage(c);
        if (sms != null) s.add(sms);
        return s;
    }

    /** Welche Apps zählen fürs Tageslimit und werden gesperrt: alle startbaren außer geschützten und „immer erlaubt“. */
    static Set<String> begrenzte(Context c, Set<String> ausnahmen) {
        Set<String> g = geschuetzt(c);
        Set<String> s = new HashSet<>();
        for (ResolveInfo r : startbare(c)) {
            String p = r.activityInfo.packageName;
            if (!g.contains(p) && !ausnahmen.contains(p)) s.add(p);
        }
        return s;
    }

    /** Sperre setzen oder aufheben. Gibt die Anzahl gesperrter Apps zurück. */
    static int sperren(Context c, boolean an, Set<String> ausnahmen) {
        if (!istInhaber(c)) return 0;
        DevicePolicyManager d = dpm(c);
        ComponentName a = admin(c);
        Set<String> ziel = an ? begrenzte(c, ausnahmen) : new HashSet<>();
        // alles, was vorher gesperrt war, aber jetzt nicht mehr sein soll, freigeben
        Ablage ab = new Ablage(c);
        Set<String> vorher = new HashSet<>(Arrays.asList(ab.text("gesperrt_liste").split(",")));
        vorher.remove("");
        List<String> frei = new ArrayList<>();
        for (String p : vorher) if (!ziel.contains(p)) frei.add(p);
        try {
            if (!frei.isEmpty()) d.setPackagesSuspended(a, frei.toArray(new String[0]), false);
            if (!ziel.isEmpty()) {
                String[] nicht = d.setPackagesSuspended(a, ziel.toArray(new String[0]), true);
                for (String n : nicht) ziel.remove(n);
            }
        } catch (Exception e) { Log.w(TAG, "sperren: " + e); }
        ab.text("gesperrt_liste", String.join(",", ziel));
        return ziel.size();
    }

    static boolean istSystemApp(Context c, String pkg) {
        try {
            ApplicationInfo ai = c.getPackageManager().getApplicationInfo(pkg, 0);
            return (ai.flags & ApplicationInfo.FLAG_SYSTEM) != 0;
        } catch (Exception e) { return false; }
    }
}
