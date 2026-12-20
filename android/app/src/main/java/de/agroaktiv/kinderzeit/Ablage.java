package de.agroaktiv.kinderzeit;

import android.content.Context;
import android.content.SharedPreferences;

import org.json.JSONArray;
import org.json.JSONObject;

import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Calendar;
import java.util.Date;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;

/** Gespeicherte Einstellungen: Server-Adresse, PIN, letzte Konfiguration vom Server, Tagesstand. */
final class Ablage {
    private final SharedPreferences p;

    Ablage(Context c) {
        // geräteverschlüsselter Speicher, damit der Wächter schon vor dem ersten Entsperren nach einem Neustart läuft
        Context dc = c.createDeviceProtectedStorageContext();
        p = dc.getSharedPreferences("kinderzeit", Context.MODE_PRIVATE);
    }

    String ortUrl() { return p.getString("ort_url", ""); }
    String name() { return p.getString("name", ""); }
    String pin() { return p.getString("pin", ""); }

    void einrichten(String ortUrl, String name, String pin) {
        SharedPreferences.Editor e = p.edit();
        if (ortUrl != null && !ortUrl.isEmpty()) e.putString("ort_url", ortUrl);
        if (name != null) e.putString("name", name);
        if (pin != null && !pin.isEmpty()) e.putString("pin", pin);
        e.apply();
    }

    /** Letzte Antwort des Servers (kz_konfig). */
    JSONObject konfig() {
        try { return new JSONObject(p.getString("konfig", "{}")); } catch (Exception e) { return new JSONObject(); }
    }

    void konfigSetzen(JSONObject k) {
        p.edit().putString("konfig", k.toString()).putLong("konfig_zeit", System.currentTimeMillis()).apply();
        String pin = k.optString("pin", "");
        if (!pin.isEmpty() && !pin.equals(pin())) p.edit().putString("pin", pin).apply();
        String n = k.optString("name", "");
        if (!n.isEmpty() && !n.equals(name())) p.edit().putString("name", n).apply();
    }

    long konfigZeit() { return p.getLong("konfig_zeit", 0); }

    static String heute() { return new SimpleDateFormat("yyyy-MM-dd", Locale.GERMANY).format(new Date()); }

    static int isoWochentag() {
        int w = Calendar.getInstance().get(Calendar.DAY_OF_WEEK);   // So=1 … Sa=7
        return w == Calendar.SUNDAY ? 7 : w - 1;
    }

    /** Limit heute in Minuten inkl. Zusatzzeit; 0 = kein Limit. */
    int limitHeute() {
        JSONObject k = konfig();
        JSONObject l = k.optJSONObject("limits");
        int m = l == null ? 0 : l.optInt(String.valueOf(isoWochentag()), 0);
        if (m <= 0) return 0;
        if (heute().equals(k.optString("tag"))) {
            int b = k.optInt("bonus", 0);
            if (b < 0) return 0;          // heute ohne Limit
            m += b;
        }
        return m;
    }

    Set<String> ausnahmen() {
        Set<String> s = new HashSet<>();
        JSONArray a = konfig().optJSONArray("ausnahmen");
        if (a != null) for (int i = 0; i < a.length(); i++) s.add(a.optString(i));
        return s;
    }

    List<String> freigegebeneInstallationen() {
        List<String> l = new ArrayList<>();
        JSONArray a = konfig().optJSONArray("installieren");
        if (a != null) for (int i = 0; i < a.length(); i++) l.add(a.optString(i));
        return l;
    }

    // --- gemeldete Nutzungsstufen (je Tag)
    boolean stufeGemeldet(int minuten) {
        return p.getStringSet("stufen_" + heute(), new HashSet<>()).contains(String.valueOf(minuten));
    }

    void stufeMerken(int minuten) {
        String key = "stufen_" + heute();
        Set<String> s = new HashSet<>(p.getStringSet(key, new HashSet<>()));
        s.add(String.valueOf(minuten));
        SharedPreferences.Editor e = p.edit().putStringSet(key, s);
        for (String k : p.getAll().keySet())             // alte Tage aufräumen
            if (k.startsWith("stufen_") && !k.equals(key)) e.remove(k);
        e.apply();
    }

    boolean merker(String k) { return p.getBoolean(k, false); }
    void merker(String k, boolean v) { p.edit().putBoolean(k, v).apply(); }
    String text(String k) { return p.getString(k, ""); }
    void text(String k, String v) { p.edit().putString(k, v).apply(); }
    long zahl(String k) { return p.getLong(k, 0); }
    void zahl(String k, long v) { p.edit().putLong(k, v).apply(); }
}
