package de.agroaktiv.kinderzeit;

import android.app.admin.DeviceAdminReceiver;
import android.app.admin.DevicePolicyManager;
import android.content.Context;
import android.content.Intent;
import android.os.PersistableBundle;

/** Geräte-Inhaber-Empfänger. Nach der Einrichtung per QR-Code: Regeln setzen und Wächter starten. */
public class Admin extends DeviceAdminReceiver {
    @Override public void onProfileProvisioningComplete(Context c, Intent i) {
        PersistableBundle x = i.getParcelableExtra(DevicePolicyManager.EXTRA_PROVISIONING_ADMIN_EXTRAS_BUNDLE);
        Einrichtung.uebernehmen(c, x);
        Regeln.anwenden(c);
        Waechter.starten(c);
    }

    @Override public void onEnabled(Context c, Intent i) {
        Regeln.anwenden(c);
        Waechter.starten(c);
    }
}
