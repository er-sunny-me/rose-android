package com.gema.gema_agent

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import org.json.JSONArray
import org.json.JSONObject
import java.security.KeyStore
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.UUID
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.Mac
import javax.crypto.SecretKey
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.PBEKeySpec
import javax.crypto.spec.SecretKeySpec

/**
 * Credential Locker (Update 9) — native vault.
 *
 * Security invariant: plaintext secrets exist ONLY inside this object
 * (and briefly in the Accessibility fill call / clipboard / vault UI
 * reveal after biometric re-auth). The Dart layer, the LLM/agent tools,
 * transcripts, memory, MCP, handoff and backups only ever receive
 * metadata (id, title, app, domain, masked username) or a boolean
 * "filled" result. No method here returns a secret to an agent path.
 *
 * At rest: entries JSON is AES-256-GCM encrypted with a random vault
 * key. The vault key is wrapped by a master-password KEK
 * (PBKDF2-HMAC-SHA256, 310k iterations) and optionally by an Android
 * Keystore key that requires user authentication (biometric/device
 * credential) within a short validity window.
 */
object CredentialVault {
    private const val PREFS = "rose_credential_vault_v1"
    private const val BIO_KEY_ALIAS = "rose_vault_biometric_v1"
    private const val TRANSFORMATION = "AES/GCM/NoPadding"
    private const val ITERATIONS = 310_000
    private const val MAX_ENTRIES = 500

    private val random = SecureRandom()
    private val mainHandler = Handler(Looper.getMainLooper())

    // Session state (memory only, cleared on lock).
    private var vaultKey: ByteArray? = null
    private var entries: JSONArray? = null
    private var unlockedUntilMs: Long = 0L
    private var biometricVerifiedUntilMs: Long = 0L

    // ------------------------------------------------------------- utils

    private fun prefs(ctx: Context) =
        ctx.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun b64(bytes: ByteArray): String =
        Base64.encodeToString(bytes, Base64.NO_WRAP)

    private fun unb64(s: String): ByteArray = Base64.decode(s, Base64.NO_WRAP)

    private fun aesGcmEncrypt(key: ByteArray, plain: ByteArray): ByteArray {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(key, "AES"))
        val iv = cipher.iv
        val ct = cipher.doFinal(plain)
        return iv + ct
    }

    private fun aesGcmDecrypt(key: ByteArray, combined: ByteArray): ByteArray {
        require(combined.size > 12) { "ciphertext too short" }
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(
            Cipher.DECRYPT_MODE,
            SecretKeySpec(key, "AES"),
            GCMParameterSpec(128, combined.copyOfRange(0, 12))
        )
        return cipher.doFinal(combined.copyOfRange(12, combined.size))
    }

    private fun deriveKek(password: String, salt: ByteArray, iterations: Int): ByteArray {
        val spec = PBEKeySpec(password.toCharArray(), salt, iterations, 256)
        return SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256")
            .generateSecret(spec).encoded
    }

    private fun autoLockMinutes(ctx: Context): Int =
        prefs(ctx).getInt("auto_lock_min", 2).coerceIn(1, 30)

    @Synchronized
    private fun sessionValid(ctx: Context): Boolean {
        if (vaultKey == null || entries == null) return false
        if (System.currentTimeMillis() > unlockedUntilMs) {
            lockInternal()
            return false
        }
        return true
    }

    @Synchronized
    private fun touch(ctx: Context) {
        unlockedUntilMs =
            System.currentTimeMillis() + autoLockMinutes(ctx) * 60_000L
    }

    @Synchronized
    private fun lockInternal() {
        vaultKey?.fill(0)
        vaultKey = null
        entries = null
        unlockedUntilMs = 0L
        biometricVerifiedUntilMs = 0L
    }

    @Synchronized
    fun lock() = lockInternal()

    /** Called by MainActivity after a successful BiometricPrompt. */
    @Synchronized
    fun markBiometricVerified() {
        biometricVerifiedUntilMs = System.currentTimeMillis() + 90_000L
    }

    private fun biometricFresh(): Boolean =
        System.currentTimeMillis() <= biometricVerifiedUntilMs

    private fun saveEntries(ctx: Context): Boolean {
        val key = vaultKey ?: return false
        val data = entries ?: return false
        return try {
            val encrypted = aesGcmEncrypt(key, data.toString().toByteArray(Charsets.UTF_8))
            prefs(ctx).edit()
                .putString("data", b64(encrypted))
                .putInt("entry_count", data.length())
                .commit()
        } catch (_: Throwable) {
            false
        }
    }

    private fun loadEntries(ctx: Context, key: ByteArray): Boolean {
        return try {
            val raw = prefs(ctx).getString("data", null)
            entries = if (raw.isNullOrEmpty()) {
                JSONArray()
            } else {
                JSONArray(String(aesGcmDecrypt(key, unb64(raw)), Charsets.UTF_8))
            }
            vaultKey = key
            touch(ctx)
            true
        } catch (_: Throwable) {
            lockInternal()
            false
        }
    }

    // ------------------------------------------------------------ status

    @Synchronized
    fun status(ctx: Context): Map<String, Any?> {
        val p = prefs(ctx)
        val exists = p.contains("wrap_master")
        val unlocked = exists && sessionValid(ctx)
        return mapOf(
            "ok" to true,
            "exists" to exists,
            "unlocked" to unlocked,
            "entryCount" to p.getInt("entry_count", 0),
            "biometricEnabled" to p.getBoolean("bio_enabled", false),
            "autoLockMinutes" to autoLockMinutes(ctx),
        )
    }

    @Synchronized
    fun setAutoLockMinutes(ctx: Context, minutes: Int): Map<String, Any?> {
        prefs(ctx).edit().putInt("auto_lock_min", minutes.coerceIn(1, 30)).apply()
        if (sessionValid(ctx)) touch(ctx)
        return status(ctx)
    }

    // ------------------------------------------------------ create/unlock

    @Synchronized
    fun create(ctx: Context, masterPassword: String): Map<String, Any?> {
        if (prefs(ctx).contains("wrap_master")) {
            return mapOf("ok" to false, "error" to "Vault pehle se bana hai")
        }
        if (masterPassword.length < 8) {
            return mapOf(
                "ok" to false,
                "error" to "Master password kam se kam 8 characters ka rakho"
            )
        }
        return try {
            val key = ByteArray(32).also { random.nextBytes(it) }
            val salt = ByteArray(16).also { random.nextBytes(it) }
            val kek = deriveKek(masterPassword, salt, ITERATIONS)
            val wrapped = aesGcmEncrypt(kek, key)
            kek.fill(0)
            prefs(ctx).edit()
                .putString("salt", b64(salt))
                .putString("wrap_master", b64(wrapped))
                .putInt("iterations", ITERATIONS)
                .putInt("entry_count", 0)
                .commit()
            entries = JSONArray()
            vaultKey = key
            touch(ctx)
            saveEntries(ctx)
            mapOf("ok" to true, "unlocked" to true)
        } catch (e: Throwable) {
            mapOf("ok" to false, "error" to "Vault nahi bana: ${e.message}")
        }
    }

    @Synchronized
    fun unlockWithMaster(ctx: Context, masterPassword: String): Map<String, Any?> {
        val p = prefs(ctx)
        val lockoutUntil = p.getLong("lockout_until", 0L)
        if (System.currentTimeMillis() < lockoutUntil) {
            val sec = (lockoutUntil - System.currentTimeMillis()) / 1000 + 1
            return mapOf(
                "ok" to false,
                "error" to "Bahut galat koshish hui. $sec second ruk kar try karo"
            )
        }
        val saltB64 = p.getString("salt", null)
        val wrapB64 = p.getString("wrap_master", null)
        if (saltB64 == null || wrapB64 == null) {
            return mapOf("ok" to false, "error" to "Vault bana hi nahi hai")
        }
        return try {
            val iterations = p.getInt("iterations", ITERATIONS)
            val kek = deriveKek(masterPassword, unb64(saltB64), iterations)
            val key = aesGcmDecrypt(kek, unb64(wrapB64))
            kek.fill(0)
            p.edit().putInt("failed_attempts", 0).apply()
            if (loadEntries(ctx, key)) {
                mapOf("ok" to true, "unlocked" to true)
            } else {
                mapOf("ok" to false, "error" to "Vault data khul nahi paya")
            }
        } catch (_: Throwable) {
            val failed = p.getInt("failed_attempts", 0) + 1
            val editor = p.edit().putInt("failed_attempts", failed)
            if (failed >= 5) {
                editor.putLong(
                    "lockout_until",
                    System.currentTimeMillis() + 60_000L
                ).putInt("failed_attempts", 0)
            }
            editor.apply()
            mapOf("ok" to false, "error" to "Master password galat hai")
        }
    }

    private fun biometricKey(createIfMissing: Boolean): SecretKey? {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getKey(BIO_KEY_ALIAS, null) as? SecretKey)?.let { return it }
        if (!createIfMissing) return null
        val builder = KeyGenParameterSpec.Builder(
            BIO_KEY_ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .setUserAuthenticationRequired(true)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            builder.setUserAuthenticationParameters(
                120,
                KeyProperties.AUTH_BIOMETRIC_STRONG or
                    KeyProperties.AUTH_DEVICE_CREDENTIAL
            )
        } else {
            @Suppress("DEPRECATION")
            builder.setUserAuthenticationValidityDurationSeconds(120)
        }
        val gen = KeyGenerator.getInstance(
            KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore"
        )
        gen.init(builder.build())
        return gen.generateKey()
    }

    /** Wrap the vault key with the biometric Keystore key. Requires an
     * unlocked session and a just-completed biometric prompt. */
    @Synchronized
    fun enableBiometric(ctx: Context): Map<String, Any?> {
        if (!sessionValid(ctx)) {
            return mapOf("ok" to false, "error" to "Pehle vault unlock karo")
        }
        if (!biometricFresh()) {
            return mapOf("ok" to false, "error" to "Pehle biometric confirm karo")
        }
        return try {
            val bioKey = biometricKey(createIfMissing = true)
                ?: return mapOf("ok" to false, "error" to "Biometric key nahi bani")
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.ENCRYPT_MODE, bioKey)
            val wrapped = cipher.iv + cipher.doFinal(vaultKey)
            prefs(ctx).edit()
                .putString("wrap_bio", b64(wrapped))
                .putBoolean("bio_enabled", true)
                .commit()
            mapOf("ok" to true, "biometricEnabled" to true)
        } catch (e: Throwable) {
            mapOf("ok" to false, "error" to "Biometric on nahi hua: ${e.message}")
        }
    }

    @Synchronized
    fun disableBiometric(ctx: Context): Map<String, Any?> {
        prefs(ctx).edit()
            .remove("wrap_bio")
            .putBoolean("bio_enabled", false)
            .commit()
        try {
            val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
            if (ks.containsAlias(BIO_KEY_ALIAS)) ks.deleteEntry(BIO_KEY_ALIAS)
        } catch (_: Throwable) {
        }
        return mapOf("ok" to true, "biometricEnabled" to false)
    }

    /** Decrypt the biometric-wrapped vault key. MainActivity must have
     * just run BiometricPrompt (auth validity window on the Keystore
     * key enforces this cryptographically). */
    @Synchronized
    fun unlockWithBiometric(ctx: Context): Map<String, Any?> {
        val wrapB64 = prefs(ctx).getString("wrap_bio", null)
            ?: return mapOf("ok" to false, "error" to "Biometric unlock on nahi hai")
        if (!biometricFresh()) {
            return mapOf("ok" to false, "error" to "Pehle biometric confirm karo")
        }
        return try {
            val bioKey = biometricKey(createIfMissing = false)
                ?: return mapOf("ok" to false, "error" to "Biometric key mili nahi")
            val combined = unb64(wrapB64)
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(
                Cipher.DECRYPT_MODE, bioKey,
                GCMParameterSpec(128, combined.copyOfRange(0, 12))
            )
            val key = cipher.doFinal(combined.copyOfRange(12, combined.size))
            if (loadEntries(ctx, key)) {
                mapOf("ok" to true, "unlocked" to true)
            } else {
                mapOf("ok" to false, "error" to "Vault data khul nahi paya")
            }
        } catch (_: Throwable) {
            mapOf(
                "ok" to false,
                "error" to "Biometric se nahi khula, master password use karo"
            )
        }
    }

    // ------------------------------------------------------------ entries

    private fun findEntry(id: String): JSONObject? {
        val arr = entries ?: return null
        for (i in 0 until arr.length()) {
            val e = arr.optJSONObject(i) ?: continue
            if (e.optString("id") == id) return e
        }
        return null
    }

    private fun stringList(e: JSONObject, key: String): List<String> {
        val arr = e.optJSONArray(key) ?: return emptyList()
        return (0 until arr.length()).mapNotNull {
            arr.optString(it).trim().takeIf { s -> s.isNotEmpty() }
        }
    }

    private fun maskUsername(username: String): String {
        if (username.isEmpty()) return ""
        val at = username.indexOf('@')
        return if (at > 1) {
            username.first() + "***" + username.substring(at)
        } else if (username.length > 2) {
            username.take(2) + "***"
        } else {
            "***"
        }
    }

    private fun metadata(e: JSONObject, includeUsername: Boolean): Map<String, Any?> =
        mapOf(
            "id" to e.optString("id"),
            "title" to e.optString("title"),
            "packages" to stringList(e, "packages"),
            "domains" to stringList(e, "domains"),
            "usernameHint" to maskUsername(e.optString("username")),
            "username" to if (includeUsername) e.optString("username") else null,
            "hasPassword" to e.optString("password").isNotEmpty(),
            "hasTotp" to e.optString("totp").isNotEmpty(),
            "notes" to e.optString("notes"),
            "trusted" to e.optBoolean("trusted", false),
            "createdAt" to e.optLong("createdAt"),
            "updatedAt" to e.optLong("updatedAt"),
            "lastUsedAt" to e.optLong("lastUsedAt"),
        )

    /** Metadata only — safe for agent/UI lists. Never contains secrets. */
    @Synchronized
    fun listMetadata(ctx: Context, includeUsername: Boolean): Map<String, Any?> {
        if (!sessionValid(ctx)) {
            return mapOf(
                "ok" to false, "locked" to true,
                "error" to "Credential Locker band hai. Pehle app me unlock karo"
            )
        }
        touch(ctx)
        val arr = entries ?: JSONArray()
        val list = (0 until arr.length()).mapNotNull { i ->
            arr.optJSONObject(i)?.let { metadata(it, includeUsername) }
        }
        return mapOf("ok" to true, "entries" to list, "count" to list.size)
    }

    @Synchronized
    fun upsert(ctx: Context, input: Map<String, Any?>): Map<String, Any?> {
        if (!sessionValid(ctx)) {
            return mapOf("ok" to false, "locked" to true, "error" to "Vault band hai")
        }
        val arr = entries ?: return mapOf("ok" to false, "error" to "Vault band hai")
        val title = (input["title"] as? String)?.trim().orEmpty()
        if (title.isEmpty()) {
            return mapOf("ok" to false, "error" to "Title zaroori hai")
        }
        val id = (input["id"] as? String)?.takeIf { it.isNotBlank() }
            ?: UUID.randomUUID().toString()
        val existing = findEntry(id)
        if (existing == null && arr.length() >= MAX_ENTRIES) {
            return mapOf("ok" to false, "error" to "Vault full hai ($MAX_ENTRIES)")
        }
        val now = System.currentTimeMillis()
        val e = existing ?: JSONObject().apply {
            put("id", id)
            put("createdAt", now)
            put("lastUsedAt", 0L)
        }
        e.put("title", title)
        e.put("packages", JSONArray((input["packages"] as? List<*>)?.map {
            it.toString().trim().lowercase()
        }?.filter { it.isNotEmpty() } ?: emptyList<String>()))
        e.put("domains", JSONArray((input["domains"] as? List<*>)?.map {
            normalizeDomain(it.toString())
        }?.filter { it.isNotEmpty() } ?: emptyList<String>()))
        e.put("username", (input["username"] as? String)?.trim().orEmpty())
        val newPassword = input["password"] as? String
        if (!newPassword.isNullOrEmpty()) e.put("password", newPassword)
        if (existing == null && e.optString("password").isEmpty()) {
            return mapOf("ok" to false, "error" to "Password zaroori hai")
        }
        val newTotp = (input["totp"] as? String)?.replace(" ", "")?.uppercase()
        if (input["clearTotp"] == true) {
            e.put("totp", "")
        } else if (!newTotp.isNullOrEmpty()) {
            e.put("totp", newTotp)
        }
        e.put("notes", (input["notes"] as? String)?.trim().orEmpty())
        e.put("trusted", input["trusted"] == true)
        e.put("updatedAt", now)
        if (existing == null) arr.put(e)
        touch(ctx)
        return if (saveEntries(ctx)) {
            mapOf("ok" to true, "entry" to metadata(e, includeUsername = true))
        } else {
            mapOf("ok" to false, "error" to "Save nahi hua")
        }
    }

    @Synchronized
    fun delete(ctx: Context, id: String): Map<String, Any?> {
        if (!sessionValid(ctx)) {
            return mapOf("ok" to false, "locked" to true, "error" to "Vault band hai")
        }
        val arr = entries ?: return mapOf("ok" to false, "error" to "Vault band hai")
        val kept = JSONArray()
        var removed = false
        for (i in 0 until arr.length()) {
            val e = arr.optJSONObject(i) ?: continue
            if (e.optString("id") == id) removed = true else kept.put(e)
        }
        if (!removed) return mapOf("ok" to false, "error" to "Entry mili nahi")
        entries = kept
        touch(ctx)
        saveEntries(ctx)
        return mapOf("ok" to true, "deleted" to true)
    }

    // ------------------------------------------- reveal / copy (UI only)

    /** Reveal is a vault-UI-only path: unlocked session + fresh biometric.
     * Agent tools never call this. */
    @Synchronized
    fun reveal(ctx: Context, id: String): Map<String, Any?> {
        if (!sessionValid(ctx)) {
            return mapOf("ok" to false, "locked" to true, "error" to "Vault band hai")
        }
        if (!biometricFresh()) {
            return mapOf(
                "ok" to false, "needsBiometric" to true,
                "error" to "Password dekhne ke liye biometric confirm karo"
            )
        }
        val e = findEntry(id)
            ?: return mapOf("ok" to false, "error" to "Entry mili nahi")
        touch(ctx)
        return mapOf("ok" to true, "password" to e.optString("password"))
    }

    private fun setSensitiveClipboard(ctx: Context, label: String, text: String) {
        val cm = ctx.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        val clip = ClipData.newPlainText(label, text)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            clip.description.extras = PersistableBundle().apply {
                putBoolean("android.content.extra.IS_SENSITIVE", true)
            }
        }
        cm.setPrimaryClip(clip)
        // Auto-clear after 30s if the clipboard still holds our secret.
        mainHandler.postDelayed({
            try {
                val current = cm.primaryClip
                val currentText = if (current != null && current.itemCount > 0) {
                    current.getItemAt(0).coerceToText(ctx)?.toString()
                } else null
                if (currentText == text) {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                        cm.clearPrimaryClip()
                    } else {
                        cm.setPrimaryClip(ClipData.newPlainText("", ""))
                    }
                }
            } catch (_: Throwable) {
            }
        }, 30_000L)
    }

    /** Copy a field to clipboard natively. Secret never crosses to Dart. */
    @Synchronized
    fun copyField(ctx: Context, id: String, field: String): Map<String, Any?> {
        if (!sessionValid(ctx)) {
            return mapOf("ok" to false, "locked" to true, "error" to "Vault band hai")
        }
        val e = findEntry(id)
            ?: return mapOf("ok" to false, "error" to "Entry mili nahi")
        val value = when (field) {
            "username" -> e.optString("username")
            "password", "totp" -> {
                if (!biometricFresh()) {
                    return mapOf(
                        "ok" to false, "needsBiometric" to true,
                        "error" to "Copy ke liye biometric confirm karo"
                    )
                }
                if (field == "password") e.optString("password")
                else totpCode(e.optString("totp")) ?: ""
            }
            else -> ""
        }
        if (value.isEmpty()) {
            return mapOf("ok" to false, "error" to "Ye field khaali hai")
        }
        setSensitiveClipboard(ctx, "rose_credential", value)
        touch(ctx)
        return mapOf(
            "ok" to true, "copied" to field,
            "note" to "Clipboard 30 second me apne aap saaf ho jayega"
        )
    }

    // ------------------------------------------------------------ TOTP

    private fun base32Decode(input: String): ByteArray? {
        val alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567"
        val clean = input.uppercase().replace(" ", "").replace("-", "")
            .trimEnd('=')
        if (clean.isEmpty()) return null
        var buffer = 0
        var bits = 0
        val out = mutableListOf<Byte>()
        for (c in clean) {
            val v = alphabet.indexOf(c)
            if (v < 0) return null
            buffer = (buffer shl 5) or v
            bits += 5
            if (bits >= 8) {
                out.add(((buffer shr (bits - 8)) and 0xFF).toByte())
                bits -= 8
            }
        }
        return out.toByteArray()
    }

    /** RFC 6238 TOTP (SHA-1, 30s, 6 digits). Generated natively; the
     * code is filled/copied, never returned to the agent. */
    fun totpCode(secret: String, atMs: Long = System.currentTimeMillis()): String? {
        val key = base32Decode(secret) ?: return null
        if (key.isEmpty()) return null
        var counter = atMs / 30_000L
        val msg = ByteArray(8)
        for (i in 7 downTo 0) {
            msg[i] = (counter and 0xFF).toByte()
            counter = counter shr 8
        }
        val mac = Mac.getInstance("HmacSHA1")
        mac.init(SecretKeySpec(key, "HmacSHA1"))
        val hash = mac.doFinal(msg)
        val offset = hash[hash.size - 1].toInt() and 0x0F
        val binary = ((hash[offset].toInt() and 0x7F) shl 24) or
            ((hash[offset + 1].toInt() and 0xFF) shl 16) or
            ((hash[offset + 2].toInt() and 0xFF) shl 8) or
            (hash[offset + 3].toInt() and 0xFF)
        return (binary % 1_000_000).toString().padStart(6, '0')
    }

    // ---------------------------------------------------- agent fill path

    fun normalizeDomain(raw: String): String {
        var d = raw.trim().lowercase()
        d = d.removePrefix("https://").removePrefix("http://")
        d = d.substringBefore('/').substringBefore('?').substringBefore(':')
        return d.removePrefix("www.")
    }

    /** Exact domain or subdomain of a registered domain. */
    fun domainMatches(registered: String, current: String): Boolean {
        val reg = normalizeDomain(registered)
        val cur = normalizeDomain(current)
        if (reg.isEmpty() || cur.isEmpty()) return false
        return cur == reg || cur.endsWith(".$reg")
    }

    /**
     * The agent fill path. Dart/agent supplies only an entry id (or
     * empty = match current app) and a field name. Native code checks
     * the foreground package / browser domain against the entry's
     * registered targets, decrypts in-memory, and fills via
     * Accessibility. The result contains no secret.
     */
    @Synchronized
    fun fillForAgent(
        ctx: Context,
        entryId: String,
        field: String,
        callback: (Map<String, Any?>) -> Unit
    ) {
        if (!sessionValid(ctx)) {
            callback(
                mapOf(
                    "ok" to false, "locked" to true, "filled" to false,
                    "error" to "Credential Locker band hai. User ko bolo pehle " +
                        "Rose app me locker unlock kare, phir dobara bole"
                )
            )
            return
        }
        val acc = AgentAccessibilityService.instance
        if (acc == null) {
            callback(
                mapOf(
                    "ok" to false, "filled" to false,
                    "error" to "Accessibility Service on nahi hai, fill nahi ho sakta"
                )
            )
            return
        }
        val currentPackage = acc.currentForegroundPackage()
        val currentDomain = acc.currentBrowserDomain()
        val arr = entries ?: JSONArray()

        fun matches(e: JSONObject): Boolean {
            val packages = stringList(e, "packages")
            val domains = stringList(e, "domains")
            if (packages.isEmpty() && domains.isEmpty()) return false
            if (currentPackage.isNotEmpty() &&
                packages.any { it.equals(currentPackage, ignoreCase = true) }
            ) return true
            if (currentDomain.isNotEmpty() &&
                domains.any { domainMatches(it, currentDomain) }
            ) return true
            return false
        }

        val entry: JSONObject? = if (entryId.isNotBlank()) {
            findEntry(entryId)
        } else {
            val candidates = (0 until arr.length()).mapNotNull {
                arr.optJSONObject(it)
            }.filter { matches(it) }
            when {
                candidates.size == 1 -> candidates.first()
                candidates.isEmpty() -> null
                else -> {
                    callback(
                        mapOf(
                            "ok" to false, "filled" to false,
                            "error" to "Is app ke liye ${candidates.size} entries hain: " +
                                candidates.joinToString(", ") { it.optString("title") } +
                                ". User se poochho kaunsi use karun"
                        )
                    )
                    return
                }
            }
        }

        if (entry == null) {
            callback(
                mapOf(
                    "ok" to false, "filled" to false,
                    "error" to "Is app/site ke liye locker me koi entry nahi mili"
                )
            )
            return
        }
        val title = entry.optString("title")
        if (!matches(entry)) {
            // Anti-phishing: exact registered package/domain only.
            callback(
                mapOf(
                    "ok" to false, "filled" to false, "mismatch" to true,
                    "entryTitle" to title,
                    "error" to "\"$title\" is app/site ke liye registered nahi hai, " +
                        "isliye password nahi bhara. Ye phishing ho sakta hai. " +
                        "User khud locker se copy kar sakta hai"
                )
            )
            return
        }

        val secret = when (field) {
            "username" -> entry.optString("username")
            "password" -> entry.optString("password")
            "totp" -> totpCode(entry.optString("totp")) ?: ""
            else -> ""
        }
        if (secret.isEmpty()) {
            callback(
                mapOf(
                    "ok" to false, "filled" to false, "entryTitle" to title,
                    "error" to "\"$title\" me $field saved nahi hai"
                )
            )
            return
        }

        touch(ctx)
        acc.fillCredentialField(secret, field) { ok, error ->
            if (ok) {
                entry.put("lastUsedAt", System.currentTimeMillis())
                saveEntries(ctx)
            }
            callback(
                mapOf(
                    "ok" to ok, "filled" to ok, "entryTitle" to title,
                    "field" to field, "error" to error
                )
            )
        }
    }

    // ------------------------------------------------------------- health

    /** Weak/duplicate report: titles + issue only, computed natively. */
    @Synchronized
    fun health(ctx: Context): Map<String, Any?> {
        if (!sessionValid(ctx)) {
            return mapOf("ok" to false, "locked" to true, "error" to "Vault band hai")
        }
        val arr = entries ?: JSONArray()
        val byHash = mutableMapOf<String, MutableList<String>>()
        val issues = mutableListOf<Map<String, Any?>>()
        for (i in 0 until arr.length()) {
            val e = arr.optJSONObject(i) ?: continue
            val title = e.optString("title")
            val password = e.optString("password")
            val hash = MessageDigest.getInstance("SHA-256")
                .digest(password.toByteArray(Charsets.UTF_8))
                .joinToString("") { "%02x".format(it) }
            byHash.getOrPut(hash) { mutableListOf() }.add(title)
            val weak = password.length < 10 ||
                password.all { it.isDigit() } ||
                password.lowercase() in setOf(
                    "password", "123456", "12345678", "qwerty", "india123"
                )
            if (weak) {
                issues.add(mapOf("title" to title, "issue" to "Kamzor password"))
            }
        }
        for ((_, titles) in byHash) {
            if (titles.size > 1) {
                for (t in titles) {
                    issues.add(
                        mapOf(
                            "title" to t,
                            "issue" to "Wahi password ${titles.size} jagah use ho raha hai"
                        )
                    )
                }
            }
        }
        touch(ctx)
        return mapOf("ok" to true, "issues" to issues, "count" to issues.size)
    }

    // ------------------------------------------------------ export/import

    /** Separate encrypted vault export (own password). Ciphertext only
     * crosses to Dart. Excluded from the memory backup by design. */
    @Synchronized
    fun exportVault(ctx: Context, exportPassword: String): Map<String, Any?> {
        if (!sessionValid(ctx)) {
            return mapOf("ok" to false, "locked" to true, "error" to "Vault band hai")
        }
        if (exportPassword.length < 8) {
            return mapOf("ok" to false, "error" to "Export password 8+ characters rakho")
        }
        return try {
            val salt = ByteArray(16).also { random.nextBytes(it) }
            val kek = deriveKek(exportPassword, salt, ITERATIONS)
            val payload = JSONObject().apply {
                put("entries", entries ?: JSONArray())
                put("exportedAt", System.currentTimeMillis())
            }
            val ct = aesGcmEncrypt(kek, payload.toString().toByteArray(Charsets.UTF_8))
            kek.fill(0)
            val envelope = JSONObject().apply {
                put("kind", "rose-credential-vault")
                put("version", 1)
                put("kdf", "PBKDF2-HMAC-SHA256")
                put("iterations", ITERATIONS)
                put("cipher", "AES-256-GCM")
                put("salt", b64(salt))
                put("ciphertext", b64(ct))
            }
            touch(ctx)
            mapOf("ok" to true, "envelope" to envelope.toString())
        } catch (e: Throwable) {
            mapOf("ok" to false, "error" to "Export nahi hua: ${e.message}")
        }
    }

    @Synchronized
    fun importVault(
        ctx: Context,
        envelopeJson: String,
        exportPassword: String,
        replace: Boolean
    ): Map<String, Any?> {
        if (!sessionValid(ctx)) {
            return mapOf("ok" to false, "locked" to true, "error" to "Vault band hai")
        }
        return try {
            val envelope = JSONObject(envelopeJson.trim())
            if (envelope.optString("kind") != "rose-credential-vault") {
                return mapOf("ok" to false, "error" to "Ye vault backup nahi hai")
            }
            val iterations = envelope.optInt("iterations", ITERATIONS)
            val kek = deriveKek(
                exportPassword, unb64(envelope.getString("salt")), iterations
            )
            val plain = try {
                aesGcmDecrypt(kek, unb64(envelope.getString("ciphertext")))
            } catch (_: Throwable) {
                kek.fill(0)
                return mapOf(
                    "ok" to false,
                    "error" to "Password galat hai ya file kharab hai. Kuch import nahi hua"
                )
            }
            kek.fill(0)
            val imported = JSONObject(String(plain, Charsets.UTF_8))
                .optJSONArray("entries") ?: JSONArray()
            val current = entries ?: JSONArray()
            var added = 0
            var skipped = 0
            if (replace) {
                entries = imported
                added = imported.length()
            } else {
                val existingIds = (0 until current.length()).mapNotNull {
                    current.optJSONObject(it)?.optString("id")
                }.toSet()
                for (i in 0 until imported.length()) {
                    val e = imported.optJSONObject(i) ?: continue
                    if (e.optString("id") in existingIds) {
                        skipped++
                    } else {
                        current.put(e)
                        added++
                    }
                }
                entries = current
            }
            touch(ctx)
            saveEntries(ctx)
            mapOf("ok" to true, "added" to added, "skipped" to skipped)
        } catch (_: Throwable) {
            mapOf("ok" to false, "error" to "Import nahi hua, file check karo")
        }
    }
}
