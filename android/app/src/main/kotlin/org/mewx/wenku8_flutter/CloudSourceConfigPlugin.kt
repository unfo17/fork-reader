package org.mewx.wenku8_flutter

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import java.io.ByteArrayOutputStream
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import java.util.concurrent.Executors
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** The cloud session vault is device-bound and excluded from Android backups. */
class CloudSourceConfigPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var context: Context
    private var channel: MethodChannel? = null
    private val io = Executors.newSingleThreadExecutor()
    private val main = android.os.Handler(android.os.Looper.getMainLooper())
    private var githubChannel: MethodChannel? = null
    private var noveliaChannel: MethodChannel? = null
    private var novalPieChannel: MethodChannel? = null
    private fun key(alias: String): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        return (store.getKey(alias, null) as? SecretKey) ?: KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").apply {
            init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
        }.generateKey()
    }
    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, "org.mewx.wenku8/cloud_sources").also { it.setMethodCallHandler(this) }
        githubChannel = MethodChannel(binding.binaryMessenger, "org.mewx.wenku8/github_sync").also {
            it.setMethodCallHandler { call, result ->
                if (call.method == "thumbnail") {
                    io.execute {
                        val thumbnail = runCatching { thumbnail(call.arguments as ByteArray) }.getOrNull()
                        main.post { result.success(thumbnail) }
                    }
                } else handle(call, result, "github_sync_secure", "reading.github-sync.v1")
            }
        }
        noveliaChannel = MethodChannel(binding.binaryMessenger, "org.mewx.wenku8/novelia_session").also {
            it.setMethodCallHandler { call, result -> handle(call, result, "novelia_session_secure", "wenku8.novelia-session.v1") }
        }
        novalPieChannel = MethodChannel(binding.binaryMessenger, "org.mewx.wenku8/novalpie_session").also {
            it.setMethodCallHandler { call, result -> handle(call, result, "novalpie_session_secure", "wenku8.novalpie-session.v1") }
        }
    }
    // Work on the vault executor, one bounded decode at a time. Re-encoding
    // keeps original file metadata and full-resolution artwork off GitHub.
    private fun thumbnail(bytes: ByteArray): ByteArray? {
        if (bytes.isEmpty() || bytes.size > 8 * 1024 * 1024) return null
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
        if (options.outWidth !in 1..32768 || options.outHeight !in 1..32768) return null
        options.inJustDecodeBounds = false
        options.inSampleSize = 1
        while (options.outWidth / options.inSampleSize > 640 ||
            options.outHeight / options.inSampleSize > 960) options.inSampleSize *= 2
        val original = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options) ?: return null
        try {
            val scale = minOf(1.0, 320.0 / original.width, 480.0 / original.height)
            val small = Bitmap.createScaledBitmap(original, (original.width * scale).toInt().coerceAtLeast(1),
                (original.height * scale).toInt().coerceAtLeast(1), true)
            try {
                val output = ByteArrayOutputStream()
                for (quality in intArrayOf(82, 60, 38)) {
                    output.reset()
                    if (small.compress(Bitmap.CompressFormat.JPEG, quality, output) && output.size() <= 65536)
                        return output.toByteArray()
                }
                return null
            } finally {
                if (small !== original) small.recycle()
            }
        } finally {
            original.recycle()
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) =
        handle(call, result, "cloud_sources_secure", "wenku8.cloud-sources.v1")

    private fun handle(call: MethodCall, result: MethodChannel.Result, vault: String, alias: String) {
        if (call.method != "read" && call.method != "write") { result.notImplemented(); return }
        io.execute {
            try {
                val prefs = context.getSharedPreferences(vault, 0)
                val value = if (call.method == "read") prefs.getString("config", null)?.let {
                    val parts = it.split(':'); require(parts.size == 2)
                    val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                    cipher.init(Cipher.DECRYPT_MODE, key(alias), GCMParameterSpec(128, Base64.decode(parts[0], Base64.NO_WRAP)))
                    cipher.doFinal(Base64.decode(parts[1], Base64.NO_WRAP)).toString(Charsets.UTF_8)
                } else {
                    val text = call.arguments as? String
                    if (text == null) check(prefs.edit().remove("config").commit()) else {
                        require(text.length <= 65536)
                        val cipher = Cipher.getInstance("AES/GCM/NoPadding"); cipher.init(Cipher.ENCRYPT_MODE, key(alias))
                        val data = Base64.encodeToString(cipher.iv, Base64.NO_WRAP) + ":" +
                            Base64.encodeToString(cipher.doFinal(text.toByteArray(Charsets.UTF_8)), Base64.NO_WRAP)
                        check(prefs.edit().putString("config", data).commit())
                    }; null
                }
                main.post { result.success(value) }
            } catch (_: Exception) { main.post { result.error("secure_storage", "无法读取或保存本机安全会话，请重试", null) } }
        }
    }
    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null); channel = null
        noveliaChannel?.setMethodCallHandler(null); noveliaChannel = null
        novalPieChannel?.setMethodCallHandler(null); novalPieChannel = null
        githubChannel?.setMethodCallHandler(null); githubChannel = null
        io.shutdown()
    }
}
