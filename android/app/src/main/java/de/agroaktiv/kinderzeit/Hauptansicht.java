package de.agroaktiv.kinderzeit;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.Intent;
import android.graphics.Color;
import android.graphics.Typeface;
import android.net.Uri;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.text.InputType;
import android.view.Gravity;
import android.view.View;
import android.widget.Button;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import android.widget.Toast;

import org.json.JSONObject;

import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** Startseite für das Kind: Zeit heute, Sperre, App wünschen. Eltern-Bereich hinter der PIN. */
public class Hauptansicht extends Activity {
    private LinearLayout inhalt;
    private final Handler h = new Handler(Looper.getMainLooper());
    private Ablage a;

    @Override protected void onCreate(Bundle b) {
        super.onCreate(b);
        a = new Ablage(this);
        ScrollView sv = new ScrollView(this);
        inhalt = new LinearLayout(this);
        inhalt.setOrientation(LinearLayout.VERTICAL);
        int p = dp(20);
        inhalt.setPadding(p, p * 2, p, p);
        sv.addView(inhalt);
        setContentView(sv);
        Waechter.starten(this);
        geteilt(getIntent());
    }

    @Override protected void onNewIntent(Intent i) { super.onNewIntent(i); geteilt(i); }

    @Override protected void onResume() {
        super.onResume();
        zeichnen();
        new Thread(() -> { Server.senden(this, Server.meldung("kz_takt")); h.post(this::zeichnen); }).start();
    }

    private void zeichnen() {
        inhalt.removeAllViews();
        titel(a.name().isEmpty() ? "Kinderzeit" : a.name());
        boolean heuteGezaehlt = Ablage.heute().equals(a.text("minuten_tag"));
        int min = heuteGezaehlt ? (int) a.zahl("minuten_heute") : 0;
        int limit = a.limitHeute();
        JSONObject k = a.konfig();
        boolean ohne = Ablage.heute().equals(k.optString("tag")) && k.optInt("bonus") < 0;
        String zeit = limit > 0 ? std(min) + " von " + std(limit) + " Std." : (ohne ? std(min) + " Std. – heute ohne Limit" : std(min) + " Std. (kein Limit)");
        zeile("Bildschirmzeit heute", zeit);
        if (a.merker("gesperrt")) {
            TextView t = zeile("Gerade gesperrt", k.optBoolean("sperre") ? "Ruhezeit oder Sperre von den Eltern" : "Zeit für heute aufgebraucht");
            t.setTextColor(Color.rgb(198, 40, 40));
        }
        if (!Regeln.istInhaber(this)) {
            TextView t = zeile("Achtung", "Kinderzeit ist nicht als Geräte-Inhaber eingerichtet. Bitte per QR-Code einrichten.");
            t.setTextColor(Color.rgb(198, 40, 40));
        }

        abstand();
        unterTitel("App wünschen");
        text("Öffne die App im Play Store über Chrome (play.google.com), tippe auf „Teilen“ und wähle Kinderzeit. Oder füge den Link hier ein:");
        EditText feld = new EditText(this);
        feld.setHint("Link oder Name der App");
        inhalt.addView(feld);
        knopf("Wunsch schicken", v -> wunschSchicken(feld.getText().toString()));

        abstand();
        knopf("Eltern-Bereich", v -> pinFragen());
        abstand();
        try {
            TextView ver = text("Version " + getPackageManager().getPackageInfo(getPackageName(), 0).versionName);
            ver.setTextColor(Color.GRAY);
        } catch (Exception ignored) { }
    }

    // ---------------------------------------------------------------- Wünsche
    private void geteilt(Intent i) {
        if (i != null && Intent.ACTION_SEND.equals(i.getAction())) {
            String t = i.getStringExtra(Intent.EXTRA_TEXT);
            if (t != null) wunschSchicken(t);
        }
    }

    private void wunschSchicken(String eingabe) {
        String t = eingabe == null ? "" : eingabe.trim();
        if (t.isEmpty()) return;
        String paket = null;
        Matcher m = Pattern.compile("[?&]id=([A-Za-z0-9_.]+)").matcher(t);
        if (m.find()) paket = m.group(1);
        else if (t.matches("[a-zA-Z][A-Za-z0-9_]*(\\.[A-Za-z0-9_]+)+")) paket = t;
        String name = paket == null ? t : t.replaceAll("https?://\\S+", "").trim();
        final String p = paket, n = name;
        new Thread(() -> {
            boolean ok = false;
            try {
                JSONObject w = Server.meldung("kz_wunsch");
                if (p != null) w.put("paket", p);
                w.put("name", n.isEmpty() ? (p == null ? "" : p) : n);
                ok = Server.senden(this, w);
            } catch (Exception ignored) { }
            boolean fertig = ok;
            h.post(() -> Toast.makeText(this, fertig ? "Wunsch geschickt – deine Eltern entscheiden." : "Hat nicht geklappt, bitte später nochmal.",
                    Toast.LENGTH_LONG).show());
        }).start();
    }

    // ---------------------------------------------------------------- Eltern-Bereich
    private void pinFragen() {
        EditText e = new EditText(this);
        e.setInputType(InputType.TYPE_CLASS_NUMBER | InputType.TYPE_NUMBER_VARIATION_PASSWORD);
        new AlertDialog.Builder(this).setTitle("Eltern-PIN").setView(e)
                .setPositiveButton("OK", (d, w) -> {
                    if (!a.pin().isEmpty() && a.pin().equals(e.getText().toString())) eltern();
                    else Toast.makeText(this, "Falsche PIN", Toast.LENGTH_SHORT).show();
                }).setNegativeButton("Abbrechen", null).show();
    }

    private void eltern() {
        inhalt.removeAllViews();
        titel("Eltern-Bereich");
        zeile("Geräte-Inhaber", Regeln.istInhaber(this) ? "ja" : "NEIN – per QR-Code neu einrichten");
        zeile("Nutzungszugriff", Regeln.nutzungszugriff(this) ? "erteilt" : "fehlt");
        if (!Regeln.nutzungszugriff(this))
            knopf("Nutzungszugriff erteilen", v -> startActivity(new Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS)));
        zeile("Standort", Regeln.standortAn(this) ? "immer" : "aus");
        zeile("Server", a.ortUrl().isEmpty() ? "nicht eingerichtet" : "verbunden" + (a.konfigZeit() > 0 ? ", zuletzt " +
                android.text.format.DateFormat.format("HH:mm", a.konfigZeit()) : ""));
        knopf("Jetzt melden", v -> {
            startForegroundService(new Intent(this, Waechter.class).putExtra("sofort", true));
            Toast.makeText(this, "Wird gemeldet …", Toast.LENGTH_SHORT).show();
        });
        knopf("Zurück", v -> zeichnen());
    }

    // ---------------------------------------------------------------- Bausteine
    private static String std(int m) { return String.format(java.util.Locale.GERMANY, "%d:%02d", m / 60, m % 60); }
    private int dp(int x) { return (int) (x * getResources().getDisplayMetrics().density); }

    private void titel(String s) {
        TextView t = new TextView(this);
        t.setText(s); t.setTextSize(26); t.setTypeface(Typeface.DEFAULT_BOLD);
        t.setPadding(0, 0, 0, dp(16));
        inhalt.addView(t);
    }

    private void unterTitel(String s) {
        TextView t = new TextView(this);
        t.setText(s); t.setTextSize(19); t.setTypeface(Typeface.DEFAULT_BOLD);
        inhalt.addView(t);
    }

    private TextView zeile(String k, String v) {
        TextView t = new TextView(this);
        t.setText(k + "\n" + v); t.setTextSize(17);
        t.setPadding(0, dp(6), 0, dp(6));
        inhalt.addView(t);
        return t;
    }

    private TextView text(String s) {
        TextView t = new TextView(this);
        t.setText(s); t.setTextSize(15);
        t.setPadding(0, dp(4), 0, dp(4));
        inhalt.addView(t);
        return t;
    }

    private void knopf(String s, View.OnClickListener l) {
        Button b = new Button(this);
        b.setText(s); b.setOnClickListener(l); b.setAllCaps(false);
        b.setGravity(Gravity.CENTER);
        inhalt.addView(b);
    }

    private void abstand() {
        View v = new View(this);
        inhalt.addView(v, new LinearLayout.LayoutParams(1, dp(18)));
    }
}
