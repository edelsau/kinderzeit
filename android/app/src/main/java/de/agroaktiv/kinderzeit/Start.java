package de.agroaktiv.kinderzeit;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

/** Nach Neustart oder Update den Wächter wieder starten. */
public class Start extends BroadcastReceiver {
    @Override public void onReceive(Context c, Intent i) { Waechter.starten(c); }
}
