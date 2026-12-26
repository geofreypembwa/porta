package com.brisk.porta

import android.annotation.SuppressLint
import android.app.Activity
import android.app.KeyguardManager
import android.content.Context
import android.content.DialogInterface
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.media.MediaScannerConnection
import android.os.Build
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.util.Base64
import android.view.View
import android.view.WindowManager
import androidx.annotation.RequiresApi
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.SecureRandom
import java.security.spec.MGF1ParameterSpec
import java.security.spec.X509EncodedKeySpec
import java.util.concurrent.Executors
import javax.crypto.AEADBadTagException
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.Mac
import javax.crypto.SecretKey
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.OAEPParameterSpec
import javax.crypto.spec.PBEKeySpec
import javax.crypto.spec.PSource
import javax.crypto.spec.SecretKeySpec

/**
 * The keys behind Haven's lock.
 *
 * One random 256-bit Haven key exists in memory while Haven is open. What is
 * saved is only that key wrapped, once per way in: the PIN, the recovery code,
 * a fingerprint and the phone's screen lock. A right PIN is one that unwraps
 * it, so neither the PIN nor a hash of it is kept. The key does not encrypt
 * file contents yet. Nothing here is ever logged.
 */
internal class HavenKeys(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "porta/haven")
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val random = SecureRandom()

    // Touched by the worker thread only.
    private var key: ByteArray? = null

    // Touched by the main thread only.
    private var prompt: CancellationSignal? = null
    private var pendingCredential: MethodChannel.Result? = null
    private var pendingBlob: String? = null

    init {
        channel.setMethodCallHandler(::handle)
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        prompt?.cancel()
        prompt = null
        pendingCredential = null
        pendingBlob = null
        worker.execute { forget() }
        worker.shutdown()
    }

    private class Failure(val code: String) : Exception(code)

    /** Answers one time only: a prompt can report both a button and an error. */
    private class OneAnswer(private val result: MethodChannel.Result) : MethodChannel.Result {
        private var answered = false

        private fun first(send: () -> Unit) {
            if (answered) return
            answered = true
            send()
        }

        override fun success(value: Any?) = first { result.success(value) }
        override fun error(code: String, message: String?, details: Any?) = first { result.error(code, message, details) }
        override fun notImplemented() = first { result.notImplemented() }
    }

    private fun handle(call: MethodCall, channelResult: MethodChannel.Result) {
        val result = OneAnswer(channelResult)
        when (call.method) {
            "status" -> background(result) { status() }
            "create" -> background(result) { create(call.text("pin")) }
            "openWithPin" -> background(result) { openWithPin(call.text("pin"), call.text("blob")) }
            "openWithCode" -> background(result) { openWithCode(call.text("code"), call.text("blob")) }
            "wrapPin" -> background(result) { wrapPin(call.text("pin"), opened()) }
            "newCode" -> background(result) { newCode(opened()) }
            "wrapFingerprint" -> background(result) {
                if (!fingerprintReady()) throw Failure("unavailable")
                wrapForPerson(FINGERPRINT, opened())
            }
            "wrapScreenLock" -> background(result) {
                if (!screenLockSet()) throw Failure("unavailable")
                wrapForPerson(SCREEN_LOCK, opened())
            }
            "openWithFingerprint" -> openWithFingerprint(call.text("blob"), result)
            "openWithScreenLock" -> openWithScreenLock(call.text("blob"), result)
            "close" -> background(result) {
                forget()
                null
            }
            "freeBytes" -> background(result) { activity.filesDir.usableSpace }
            "forgetThumbnails" -> background(result) {
                listOf("porta-image-thumbnails", "porta-video-thumbnails")
                    .forEach { File(activity.cacheDir, it).deleteRecursively() }
                null
            }
            "mediaChanged" -> {
                val paths = call.argument<List<String>>("paths").orEmpty().toTypedArray()
                MediaScannerConnection.scanFile(activity.applicationContext, paths, null, null)
                result.success(null)
            }
            "secure" -> {
                if (call.argument<Boolean>("on") == true) {
                    activity.window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                } else {
                    activity.window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                }
                // Android 14 hides such a screen, the recovery code with it, from
                // accessibility services that are not accessibility tools.
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                    activity.window.decorView.setAccessibilityDataSensitive(
                        if (call.argument<Boolean>("on") == true) {
                            View.ACCESSIBILITY_DATA_SENSITIVE_YES
                        } else {
                            View.ACCESSIBILITY_DATA_SENSITIVE_AUTO
                        },
                    )
                }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun MethodCall.text(name: String): String = argument<String>(name) ?: ""

    private fun background(result: MethodChannel.Result, block: () -> Any?) {
        worker.execute {
            val answer = runCatching(block)
            main.post { answer(result, answer) }
        }
    }

    /** Sends a value, or only a short code: messages could describe the key store. */
    private fun answer(result: MethodChannel.Result, answer: Result<Any?>) {
        answer.fold({ result.success(it) }, { error ->
            val code = when (error) {
                is Failure -> error.code
                is KeyPermanentlyInvalidatedException -> "stale"
                else -> "keystore"
            }
            result.error(code, null, null)
        })
    }

    private fun opened(): ByteArray = key ?: throw Failure("closed")

    private fun open(next: ByteArray) {
        forget()
        key = next
    }

    private fun forget() {
        key?.fill(0)
        key = null
    }

    // What this phone offers --------------------------------------------------

    private fun status(): Map<String, Any?> = mapOf(
        "screenLock" to screenLockSet(),
        "fingerprint" to fingerprintReady(),
        // Runs while the phone sleeps and ignores changes to the date.
        "elapsed" to SystemClock.elapsedRealtime(),
        "boot" to Settings.Global.getInt(activity.contentResolver, Settings.Global.BOOT_COUNT, 0),
    )

    private fun keyguard() = activity.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager

    private fun screenLockSet() = keyguard().isDeviceSecure

    @Suppress("DEPRECATION")
    @SuppressLint("MissingPermission")
    private fun fingerprintReady(): Boolean = when {
        Build.VERSION.SDK_INT >= 30 -> activity.getSystemService(BiometricManager::class.java)
            ?.canAuthenticate(BiometricManager.Authenticators.BIOMETRIC_STRONG) == BiometricManager.BIOMETRIC_SUCCESS
        Build.VERSION.SDK_INT == 29 -> activity.getSystemService(BiometricManager::class.java)
            ?.canAuthenticate() == BiometricManager.BIOMETRIC_SUCCESS
        Build.VERSION.SDK_INT == 28 -> activity.getSystemService(
            android.hardware.fingerprint.FingerprintManager::class.java,
        )?.let { it.isHardwareDetected && it.hasEnrolledFingerprints() } == true
        else -> false
    }

    // PIN and recovery code ---------------------------------------------------

    /** Makes a new Haven key. Called only when there is no Haven yet. */
    private fun create(pin: String): Map<String, Any?> {
        val fresh = ByteArray(32).also(random::nextBytes)
        val store = keyStore()
        for (alias in listOf(PIN, FINGERPRINT, SCREEN_LOCK)) store.deleteEntry(alias)
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_HMAC_SHA256, KEY_STORE)
        generator.init(KeyGenParameterSpec.Builder(PIN, KeyProperties.PURPOSE_SIGN).build())
        generator.generateKey()
        val code = newCode(fresh)
        val answer = mapOf(
            "pin" to wrapPin(pin, fresh),
            "code" to code["code"],
            "codeBlob" to code["blob"],
            // Without this copy a forgotten PIN needs the recovery code.
            "screenLock" to if (screenLockSet()) {
                runCatching { wrapForPerson(SCREEN_LOCK, fresh) }.getOrNull()
            } else {
                null
            },
        )
        open(fresh)
        return answer
    }

    private fun wrapPin(pin: String, secret: ByteArray): String =
        seal(secret, PIN) { salt, rounds, digest -> pinKey(pin, salt, rounds, digest) }

    private fun openWithPin(pin: String, blob: String): Boolean {
        val found = unseal(blob, PIN) { salt, rounds, digest -> pinKey(pin, salt, rounds, digest) } ?: return false
        open(found)
        return true
    }

    /**
     * The PIN stretched, then mixed with a key that never leaves this phone's
     * key store: a copy of Haven's files elsewhere cannot be tried PIN by PIN.
     */
    private fun pinKey(pin: String, salt: ByteArray, rounds: Int, digest: String): ByteArray {
        val local = keyStore().getKey(PIN, null) as? SecretKey ?: throw Failure("keystore")
        val stretched = stretch(pin, salt, rounds, digest)
        return Mac.getInstance("HmacSHA256").run {
            init(local)
            doFinal(stretched)
        }
    }

    /** 100 random bits as five groups of four letters and digits. */
    private fun newCode(secret: ByteArray): Map<String, String> {
        val letters = CharArray(20) { ALPHABET[random.nextInt(ALPHABET.length)] }
        val code = String(letters)
        // No key store here: the code must still work if the phone loses it.
        val blob = seal(secret, CODE) { salt, rounds, digest -> stretch(code, salt, rounds, digest) }
        return mapOf("code" to code.chunked(4).joinToString("-"), "blob" to blob)
    }

    private fun openWithCode(code: String, blob: String): Boolean {
        // People write 0 as O and 1 as I or L; the alphabet has none of those letters.
        val clean = code.uppercase(java.util.Locale.ROOT)
            .replace('O', '0').replace('I', '1').replace('L', '1')
            .filter { it in ALPHABET }
        if (clean.length != 20) return false
        val found = unseal(blob, CODE) { salt, rounds, digest -> stretch(clean, salt, rounds, digest) } ?: return false
        open(found)
        return true
    }

    private fun stretch(text: String, salt: ByteArray, rounds: Int, digest: String): ByteArray {
        if (rounds !in 1..MAX_ROUNDS || digest !in listOf("SHA1", "SHA256")) throw Failure("damaged")
        val spec = PBEKeySpec(text.toCharArray(), salt, rounds, 256)
        try {
            return SecretKeyFactory.getInstance("PBKDF2WithHmac$digest").generateSecret(spec).encoded
        } finally {
            spec.clearPassword()
        }
    }

    /** version.digest.rounds.salt.iv.sealed */
    private fun seal(secret: ByteArray, purpose: String, derive: (ByteArray, Int, String) -> ByteArray): String {
        val digest = if (Build.VERSION.SDK_INT >= 26) "SHA256" else "SHA1"
        val salt = ByteArray(16).also(random::nextBytes)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(derive(salt, ROUNDS, digest), "AES"))
        cipher.updateAAD(purpose.toByteArray())
        val sealed = cipher.doFinal(secret)
        return listOf("1", digest, "$ROUNDS", encode(salt), encode(cipher.iv), encode(sealed)).joinToString(".")
    }

    /** The secret, or null when the PIN or code is wrong. */
    private fun unseal(blob: String, purpose: String, derive: (ByteArray, Int, String) -> ByteArray): ByteArray? {
        val parts = blob.split(".")
        if (parts.size != 6 || parts[0] != "1") throw Failure("damaged")
        val rounds = parts[2].toIntOrNull() ?: throw Failure("damaged")
        val salt = decode(parts[3])
        val wrapping = derive(salt, rounds, parts[1])
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, SecretKeySpec(wrapping, "AES"), GCMParameterSpec(128, decode(parts[4])))
        cipher.updateAAD(purpose.toByteArray())
        return try {
            cipher.doFinal(decode(parts[5]))
        } catch (_: AEADBadTagException) {
            null
        }
    }

    // Fingerprint and screen lock ---------------------------------------------

    /**
     * Wraps [secret] with a public key whose private half the key store uses
     * only after the person has shown a fingerprint or the screen lock.
     */
    private fun wrapForPerson(alias: String, secret: ByteArray): String {
        val builder = KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_DECRYPT)
            .setKeySize(2048)
            .setDigests(KeyProperties.DIGEST_SHA256, KeyProperties.DIGEST_SHA1)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_RSA_OAEP)
            .setUserAuthenticationRequired(true)
        if (alias == FINGERPRINT) {
            // One use per fingerprint, and void once another finger is added.
            builder.setInvalidatedByBiometricEnrollment(true)
            if (Build.VERSION.SDK_INT >= 30) {
                builder.setUserAuthenticationParameters(0, KeyProperties.AUTH_BIOMETRIC_STRONG)
            }
        } else if (Build.VERSION.SDK_INT >= 30) {
            builder.setUserAuthenticationParameters(CREDENTIAL_SECONDS, KeyProperties.AUTH_DEVICE_CREDENTIAL)
        } else {
            @Suppress("DEPRECATION")
            builder.setUserAuthenticationValidityDurationSeconds(CREDENTIAL_SECONDS)
        }
        val generator = KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_RSA, KEY_STORE)
        generator.initialize(builder.build())
        val pair = generator.generateKeyPair()
        // Outside the key store, where the public half has no conditions.
        val public = KeyFactory.getInstance("RSA").generatePublic(X509EncodedKeySpec(pair.public.encoded))
        val cipher = Cipher.getInstance(RSA)
        cipher.init(Cipher.ENCRYPT_MODE, public, OAEP)
        return encode(cipher.doFinal(secret))
    }

    private fun personCipher(alias: String): Cipher {
        val private = keyStore().getKey(alias, null) as? PrivateKey ?: throw Failure("stale")
        return Cipher.getInstance(RSA).apply { init(Cipher.DECRYPT_MODE, private, OAEP) }
    }

    private fun openWithFingerprint(blob: String, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < 28) {
            result.error("unavailable", null, null)
            return
        }
        worker.execute {
            val cipher = runCatching { personCipher(FINGERPRINT) }
            main.post {
                cipher.fold({ askFingerprint(it, blob, result) }, { answer(result, Result.failure(it)) })
            }
        }
    }

    @RequiresApi(28)
    private fun askFingerprint(cipher: Cipher, blob: String, result: MethodChannel.Result) {
        val signal = startPrompt()
        val builder = BiometricPrompt.Builder(activity)
            .setTitle("Open Haven")
            .setNegativeButton("Use PIN", activity.mainExecutor, DialogInterface.OnClickListener { _, _ ->
                prompt = null
                result.error("cancelled", null, null)
            })
        if (Build.VERSION.SDK_INT >= 30) {
            builder.setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_STRONG)
        }
        builder.build().authenticate(
            BiometricPrompt.CryptoObject(cipher), signal, activity.mainExecutor,
            once(result) { shown ->
                val ready = shown.cryptoObject?.cipher ?: throw Failure("keystore")
                ready.doFinal(decode(blob))
            },
        )
    }

    private fun openWithScreenLock(blob: String, result: MethodChannel.Result) {
        if (!screenLockSet()) {
            result.error("unavailable", null, null)
            return
        }
        if (Build.VERSION.SDK_INT >= 30) {
            BiometricPrompt.Builder(activity)
                .setTitle("Confirm it’s you")
                .setSubtitle("Use this phone’s screen lock")
                .setAllowedAuthenticators(BiometricManager.Authenticators.DEVICE_CREDENTIAL)
                .build()
                .authenticate(startPrompt(), activity.mainExecutor, once(result) { screenLockSecret(blob) })
            return
        }
        @Suppress("DEPRECATION")
        val intent = keyguard().createConfirmDeviceCredentialIntent("Confirm it’s you", "Use this phone’s screen lock")
        if (intent == null || pendingCredential != null) {
            result.error("unavailable", null, null)
            return
        }
        pendingCredential = result
        pendingBlob = blob
        @Suppress("DEPRECATION")
        activity.startActivityForResult(intent, REQUEST_CREDENTIAL)
    }

    /** Returns true when the answer was meant for Haven. */
    fun activityResult(request: Int, code: Int): Boolean {
        if (request != REQUEST_CREDENTIAL) return false
        val result = pendingCredential
        val blob = pendingBlob
        pendingCredential = null
        pendingBlob = null
        if (result == null || blob == null) return true
        if (code != Activity.RESULT_OK) {
            result.error("cancelled", null, null)
        } else {
            openWith(result) { screenLockSecret(blob) }
        }
        return true
    }

    private fun screenLockSecret(blob: String): ByteArray = personCipher(SCREEN_LOCK).doFinal(decode(blob))

    private fun openWith(result: MethodChannel.Result, secret: () -> ByteArray) = background(result) {
        val found = secret()
        if (found.size != 32) throw Failure("damaged")
        open(found)
        true
    }

    private fun startPrompt(): CancellationSignal {
        prompt?.cancel()
        return CancellationSignal().also { prompt = it }
    }

    @RequiresApi(28)
    private fun once(
        result: MethodChannel.Result,
        secret: (BiometricPrompt.AuthenticationResult) -> ByteArray,
    ) = object : BiometricPrompt.AuthenticationCallback() {
        override fun onAuthenticationSucceeded(shown: BiometricPrompt.AuthenticationResult) {
            prompt = null
            openWith(result) { secret(shown) }
        }

        override fun onAuthenticationError(code: Int, message: CharSequence?) {
            prompt = null
            result.error(
                when (code) {
                    BiometricPrompt.BIOMETRIC_ERROR_LOCKOUT, BiometricPrompt.BIOMETRIC_ERROR_LOCKOUT_PERMANENT -> "lockout"
                    BiometricPrompt.BIOMETRIC_ERROR_CANCELED, BiometricPrompt.BIOMETRIC_ERROR_USER_CANCELED,
                    BiometricPrompt.BIOMETRIC_ERROR_TIMEOUT -> "cancelled"
                    else -> "unavailable"
                },
                null, null,
            )
        }
    }

    private fun keyStore(): KeyStore = KeyStore.getInstance(KEY_STORE).apply { load(null) }

    private fun encode(bytes: ByteArray) = Base64.encodeToString(bytes, Base64.NO_WRAP or Base64.URL_SAFE)

    private fun decode(text: String): ByteArray = try {
        Base64.decode(text, Base64.NO_WRAP or Base64.URL_SAFE)
    } catch (_: IllegalArgumentException) {
        throw Failure("damaged")
    }

    private companion object {
        const val KEY_STORE = "AndroidKeyStore"
        const val PIN = "porta.haven.pin"
        const val CODE = "porta.haven.code"
        const val FINGERPRINT = "porta.haven.fingerprint"
        const val SCREEN_LOCK = "porta.haven.screenlock"
        const val ROUNDS = 210_000
        const val MAX_ROUNDS = 5_000_000
        const val CREDENTIAL_SECONDS = 30
        const val REQUEST_CREDENTIAL = 7421

        /** Crockford's base 32: no I, L, O or U. */
        const val ALPHABET = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"
        const val RSA = "RSA/ECB/OAEPWithSHA-256AndMGF1Padding"

        // Android's key store uses SHA-1 inside MGF1 whatever the main digest is.
        val OAEP = OAEPParameterSpec("SHA-256", "MGF1", MGF1ParameterSpec.SHA1, PSource.PSpecified.DEFAULT)
    }
}
