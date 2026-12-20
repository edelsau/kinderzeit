package de.agroaktiv.kinderzeit;

import android.app.usage.UsageEvents;
import android.app.usage.UsageStatsManager;
import android.content.Context;

import java.util.Calendar;
import java.util.HashMap;
import java.util.Map;
import java.util.Set;

/** Bildschirmzeit heute: Summe der Vordergrundzeit aller begrenzten Apps seit Mitternacht. */
final class Nutzung {

    static long mitternacht() {
        Calendar k = Calendar.getInstance();
        k.set(Calendar.HOUR_OF_DAY, 0);
        k.set(Calendar.MINUTE, 0);
        k.set(Calendar.SECOND, 0);
        k.set(Calendar.MILLISECOND, 0);
        return k.getTimeInMillis();
    }

    /** Minuten heute für die gegebenen Apps. */
    static int minutenHeute(Context c, Set<String> apps) {
        UsageStatsManager u = (UsageStatsManager) c.getSystemService(Context.USAGE_STATS_SERVICE);
        long von = mitternacht(), jetzt = System.currentTimeMillis();
        UsageEvents ev = u.queryEvents(von, jetzt);
        Map<String, Long> offen = new HashMap<>();   // Paket -> Beginn Vordergrund
        long summe = 0;
        UsageEvents.Event e = new UsageEvents.Event();
        while (ev.hasNextEvent()) {
            ev.getNextEvent(e);
            String p = e.getPackageName();
            int t = e.getEventType();
            if (t == UsageEvents.Event.ACTIVITY_RESUMED) {
                if (apps.contains(p) && !offen.containsKey(p)) offen.put(p, e.getTimeStamp());
            } else if (t == UsageEvents.Event.ACTIVITY_PAUSED || t == UsageEvents.Event.ACTIVITY_STOPPED) {
                Long b = offen.remove(p);
                if (b != null) summe += e.getTimeStamp() - b;
            } else if (t == UsageEvents.Event.SCREEN_NON_INTERACTIVE || t == UsageEvents.Event.DEVICE_SHUTDOWN) {
                for (Long b : offen.values()) summe += e.getTimeStamp() - b;
                offen.clear();
            }
        }
        for (Long b : offen.values()) summe += jetzt - b;   // gerade offen
        return (int) (summe / 60000);
    }
}
