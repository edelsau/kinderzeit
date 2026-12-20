package de.agroaktiv.kinderzeit;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageInstaller;
import android.util.Log;

/** Rückmeldung von Installation/Entfernen (Selbst-Update, nicht freigegebene Apps). */
public class Installation extends BroadcastReceiver {
    @Override public void onReceive(Context c, Intent i) {
        int st = i.getIntExtra(PackageInstaller.EXTRA_STATUS, -999);
        Log.i("Kinderzeit", "Installation: " + st + " " + i.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE));
        if (st != PackageInstaller.STATUS_SUCCESS && st != PackageInstaller.STATUS_PENDING_USER_ACTION) {
            Regeln.anwenden(c);   // fehlgeschlagen: Sperren sofort wieder setzen
        }
        if (st == PackageInstaller.STATUS_PENDING_USER_ACTION) {
            Intent bestaetigen = i.getParcelableExtra(Intent.EXTRA_INTENT);
            if (bestaetigen != null) {
                bestaetigen.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                try { c.startActivity(bestaetigen); } catch (Exception ignored) { }
            }
        }
    }
}
