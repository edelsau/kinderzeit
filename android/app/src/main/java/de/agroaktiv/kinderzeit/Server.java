package de.agroaktiv.kinderzeit;

import android.content.Context;
import android.util.Log;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;

/** Verbindung zum MDM-Server (gleicher Eingang wie die iPhone-App: POST https://mdm.agroaktiv.de/ort/<token>). */
final class Server {
    private static final String TAG = "Kinderzeit";

    /** Schickt eine Meldung; die Antwort enthält die aktuelle Konfiguration, die gleich gespeichert wird. */
    static boolean senden(Context c, JSONObject meldung) {
        Ablage a = new Ablage(c);
        String url = a.ortUrl();
        if (url.isEmpty()) return false;
        try {
            meldung.put("app", "kz");
            meldung.put("plattform", "android");
            if (!meldung.has("tst")) meldung.put("tst", System.currentTimeMillis() / 1000);
            HttpURLConnection h = (HttpURLConnection) new URL(url).openConnection();
            h.setConnectTimeout(15000);
            h.setReadTimeout(20000);
            h.setRequestMethod("POST");
            h.setDoOutput(true);
            h.setRequestProperty("Content-Type", "application/json");
            byte[] b = meldung.toString().getBytes(StandardCharsets.UTF_8);
            try (OutputStream o = h.getOutputStream()) { o.write(b); }
            int code = h.getResponseCode();
            if (code != 200) { Log.w(TAG, "Server " + code); return false; }
            String antwort = lesen(h.getInputStream());
            JSONArray arr = new JSONArray(antwort.isEmpty() ? "[]" : antwort);
            for (int i = 0; i < arr.length(); i++) {
                JSONObject k = arr.optJSONObject(i);
                if (k != null && "kz_konfig".equals(k.optString("_type"))) a.konfigSetzen(k);
            }
            return true;
        } catch (Exception e) {
            Log.w(TAG, "senden: " + e);
            return false;
        }
    }

    static String lesen(InputStream in) throws Exception {
        ByteArrayOutputStream o = new ByteArrayOutputStream();
        byte[] buf = new byte[8192];
        int n;
        while ((n = in.read(buf)) > 0) o.write(buf, 0, n);
        in.close();
        return o.toString("UTF-8");
    }

    static JSONObject meldung(String typ) {
        JSONObject j = new JSONObject();
        try { j.put("_type", typ); } catch (Exception ignored) { }
        return j;
    }
}
