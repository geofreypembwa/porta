package com.brisk.porta

import android.content.Context
import android.media.AudioDeviceInfo
import android.media.AudioManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Tells music that another app interrupted whether the phone is quiet again.
 * It says only that something sounds, never what or which app. It needs no
 * Activity, so it keeps answering while the audio service holds the engine.
 */
object SoundState {
    fun register(context: Context, messenger: BinaryMessenger) {
        val audio = context.applicationContext.getSystemService(AudioManager::class.java)
        MethodChannel(messenger, "porta/sound").setMethodCallHandler { call, result ->
            // A phone call, a voice call in any app, or ringing.
            if (call.method == "call") {
                result.success(audio.mode != AudioManager.MODE_NORMAL)
                return@setMethodCallHandler
            }
            if (call.method != "state") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            result.success(
                mapOf(
                    // A call or a voice message being recorded is not quiet,
                    // though no music plays.
                    "busy" to (audio.isMusicActive ||
                        audio.mode != AudioManager.MODE_NORMAL ||
                        audio.activeRecordingConfigurations.isNotEmpty()),
                    "headphones" to audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
                        .any { isPrivate(it.type) },
                ),
            )
        }
    }

    private fun isPrivate(type: Int) =
        type == AudioDeviceInfo.TYPE_WIRED_HEADSET ||
            type == AudioDeviceInfo.TYPE_WIRED_HEADPHONES ||
            type == AudioDeviceInfo.TYPE_USB_HEADSET ||
            type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP ||
            type == AudioDeviceInfo.TYPE_HEARING_AID ||
            type == AudioDeviceInfo.TYPE_BLE_HEADSET
}
