package com.ryanheise.audioservice

import androidx.core.app.ServiceCompat

/**
 * Closes the playback notification once nothing is left to play.
 *
 * While PORTA is open its Activity stays bound to the plugin's service, so the
 * plugin's own stop only cancels the notification, and Android ignores that for
 * a service still in the foreground. This lives in the plugin's package because
 * the running service is visible only there.
 */
object PlaybackNotification {
    fun close() {
        val service = AudioService.instance ?: return
        ServiceCompat.stopForeground(service, ServiceCompat.STOP_FOREGROUND_REMOVE)
    }
}
