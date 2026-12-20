package de.agroaktiv.kinderzeit;

import android.app.Activity;
import android.app.admin.DevicePolicyManager;
import android.content.Context;
import android.content.Intent;
import android.os.Bundle;
import android.os.PersistableBundle;

/** Einrichtung per QR-Code (Android 10+): Modus „vollständig verwaltetes Gerät“ wählen und Regeln bestätigen. */
public final class Einrichtung {
    static void uebernehmen(Context c, PersistableBundle x) {
        if (x == null) return;
        new Ablage(c).einrichten(x.getString("ort_url"), x.getString("name"), x.getString("pin"));
    }

    public static class Modus extends Activity {
        @Override protected void onCreate(Bundle b) {
            super.onCreate(b);
            PersistableBundle x = getIntent().getParcelableExtra(DevicePolicyManager.EXTRA_PROVISIONING_ADMIN_EXTRAS_BUNDLE);
            uebernehmen(this, x);
            Intent r = new Intent();
            r.putExtra(DevicePolicyManager.EXTRA_PROVISIONING_MODE, DevicePolicyManager.PROVISIONING_MODE_FULLY_MANAGED_DEVICE);
            if (x != null) r.putExtra(DevicePolicyManager.EXTRA_PROVISIONING_ADMIN_EXTRAS_BUNDLE, x);
            setResult(RESULT_OK, r);
            finish();
        }
    }

    public static class Regeln extends Activity {
        @Override protected void onCreate(Bundle b) {
            super.onCreate(b);
            PersistableBundle x = getIntent().getParcelableExtra(DevicePolicyManager.EXTRA_PROVISIONING_ADMIN_EXTRAS_BUNDLE);
            uebernehmen(this, x);
            de.agroaktiv.kinderzeit.Regeln.anwenden(this);
            Waechter.starten(this);
            setResult(RESULT_OK);
            finish();
        }
    }
}
