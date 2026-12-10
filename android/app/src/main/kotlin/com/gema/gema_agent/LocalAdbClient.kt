package com.gema.gema_agent

import android.content.Context
import android.util.Base64
import android.util.Log
import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.File
import java.io.OutputStream
import java.math.BigInteger
import java.net.InetSocketAddress
import java.net.Socket
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.KeyFactory
import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.interfaces.RSAPrivateKey
import java.security.interfaces.RSAPublicKey
import java.security.spec.PKCS8EncodedKeySpec
import java.security.spec.X509EncodedKeySpec
import java.util.concurrent.atomic.AtomicInteger
import javax.crypto.Cipher

class LocalAdbClient(private val context: Context) {

    companion object {
        private const val A_SYNC = 0x434e5953
        private const val A_CNXN = 0x4e584e43
        private const val A_OPEN = 0x4e45504f
        private const val A_OKAY = 0x59414b4f
        private const val A_CLSE = 0x45534c43
        private const val A_WRTE = 0x45545257
        private const val A_AUTH = 0x48545541

        private const val ADB_VERSION = 0x01000001
        private const val MAX_DATA = 1024 * 1024
        private const val AUTH_TOKEN = 1
        private const val AUTH_SIGNATURE = 2
        private const val AUTH_RSAPUBLICKEY = 3

        private const val DEFAULT_HOST = "127.0.0.1"
        private const val DEFAULT_PORT = 5555

        private val SHA1_PREFIX = byteArrayOf(
            0x30, 0x21, 0x30, 0x09, 0x06, 0x05, 0x2b, 0x0e,
            0x03, 0x02, 0x1a, 0x05, 0x00, 0x04, 0x14
        )
    }

    private data class AdbPacket(
        val command: Int,
        val arg0: Int,
        val arg1: Int,
        val payload: ByteArray
    )

    private val localIdCounter = AtomicInteger(1)
    private val keyPair: KeyPair by lazy { loadOrCreateKeyPair() }

    @Synchronized
    private fun loadOrCreateKeyPair(): KeyPair {
        val privFile = File(context.filesDir, "gema_adb_rsa.priv")
        val pubFile = File(context.filesDir, "gema_adb_rsa.pub")
        if (privFile.exists() && pubFile.exists()) {
            try {
                val kf = KeyFactory.getInstance("RSA")
                val priv = kf.generatePrivate(PKCS8EncodedKeySpec(privFile.readBytes()))
                val pub = kf.generatePublic(X509EncodedKeySpec(pubFile.readBytes()))
                return KeyPair(pub, priv)
            } catch (_: Throwable) {
            }
        }
        val kpg = KeyPairGenerator.getInstance("RSA")
        kpg.initialize(2048)
        val kp = kpg.generateKeyPair()
        privFile.writeBytes(kp.private.encoded)
        pubFile.writeBytes(kp.public.encoded)
        return kp
    }

    fun testConnection(
        host: String = DEFAULT_HOST,
        port: Int = DEFAULT_PORT,
        timeoutMs: Int = 30000,
        allowAuthPrompt: Boolean = true
    ): Map<String, Any?> {
        return try {
            connectAndRun(host, port, timeoutMs, allowAuthPrompt) { _, _ ->
                // Connected & authenticated!
            }
            mapOf("ok" to true, "host" to host, "port" to port)
        } catch (t: Throwable) {
            val msg = t.message ?: t.javaClass.simpleName
            Log.w("LocalAdbClient", "testConnection failed: $msg")
            mapOf("ok" to false, "host" to host, "port" to port, "error" to msg)
        }
    }

    fun isAvailable(host: String = DEFAULT_HOST, port: Int = DEFAULT_PORT): Boolean {
        return try {
            Socket().use { s ->
                s.connect(InetSocketAddress(host, port), 500)
                true
            }
        } catch (_: Throwable) {
            false
        }
    }

    fun runShell(
        command: String,
        host: String = DEFAULT_HOST,
        port: Int = DEFAULT_PORT,
        timeoutMs: Int = 15000,
        allowAuthPrompt: Boolean = false
    ): Map<String, Any?> {
        return try {
            var output = ""
            connectAndRun(host, port, timeoutMs, allowAuthPrompt) { inp, out ->
                val localId = localIdCounter.getAndIncrement()
                val dest = "shell:$command\u0000".toByteArray(Charsets.UTF_8)
                writePacket(out, A_OPEN, localId, 0, dest)

                val buf = ByteArrayOutputStream()
                var remoteId = 0
                while (true) {
                    val pkt = readPacket(inp)
                    when (pkt.command) {
                        A_OKAY -> {
                            if (pkt.arg1 == localId) {
                                remoteId = pkt.arg0
                            }
                        }
                        A_WRTE -> {
                            if (pkt.arg1 == localId) {
                                buf.write(pkt.payload)
                                writePacket(out, A_OKAY, localId, pkt.arg0, ByteArray(0))
                            }
                        }
                        A_CLSE -> {
                            if (pkt.arg1 == localId) {
                                writePacket(out, A_CLSE, localId, if (remoteId != 0) remoteId else pkt.arg0, ByteArray(0))
                                break
                            }
                        }
                    }
                }
                output = buf.toString(Charsets.UTF_8.name())
            }
            mapOf("ok" to true, "output" to output.trimEnd())
        } catch (t: Throwable) {
            mapOf("ok" to false, "error" to (t.message ?: t.javaClass.simpleName))
        }
    }

    fun runShellBytes(
        command: String,
        host: String = DEFAULT_HOST,
        port: Int = DEFAULT_PORT,
        timeoutMs: Int = 15000
    ): Result<ByteArray> {
        return try {
            var bytes = ByteArray(0)
            connectAndRun(host, port, timeoutMs) { inp, out ->
                val localId = localIdCounter.getAndIncrement()
                val dest = "shell:$command\u0000".toByteArray(Charsets.UTF_8)
                writePacket(out, A_OPEN, localId, 0, dest)

                val buf = ByteArrayOutputStream()
                var remoteId = 0
                while (true) {
                    val pkt = readPacket(inp)
                    when (pkt.command) {
                        A_OKAY -> if (pkt.arg1 == localId) remoteId = pkt.arg0
                        A_WRTE -> {
                            if (pkt.arg1 == localId) {
                                buf.write(pkt.payload)
                                writePacket(out, A_OKAY, localId, pkt.arg0, ByteArray(0))
                            }
                        }
                        A_CLSE -> {
                            if (pkt.arg1 == localId) {
                                writePacket(out, A_CLSE, localId, if (remoteId != 0) remoteId else pkt.arg0, ByteArray(0))
                                break
                            }
                        }
                    }
                }
                bytes = buf.toByteArray()
            }
            Result.success(bytes)
        } catch (t: Throwable) {
            Result.failure(t)
        }
    }

    private fun connectAndRun(
        host: String,
        port: Int,
        timeoutMs: Int,
        allowAuthPrompt: Boolean = true,
        block: (DataInputStream, OutputStream) -> Unit
    ) {
        Socket().use { socket ->
            socket.connect(InetSocketAddress(host, port), 3000)
            socket.soTimeout = timeoutMs
            val inp = DataInputStream(socket.getInputStream())
            val out = socket.getOutputStream()

            val banner = "host::\u0000".toByteArray(Charsets.UTF_8)
            writePacket(out, A_CNXN, ADB_VERSION, MAX_DATA, banner)

            var triedSignature = false
            var sentPubKey = false
            while (true) {
                val pkt = readPacket(inp)
                when (pkt.command) {
                    A_CNXN -> {
                        block(inp, out)
                        return
                    }
                    A_AUTH -> {
                        if (pkt.arg0 == AUTH_TOKEN) {
                            if (!triedSignature) {
                                triedSignature = true
                                val sig = signToken(pkt.payload)
                                writePacket(out, A_AUTH, AUTH_SIGNATURE, 0, sig)
                            } else if (!allowAuthPrompt) {
                                throw IllegalStateException(
                                    "Tap 'Connect & Authorize' and tap Always Allow on USB debugging popup"
                                )
                            } else if (!sentPubKey) {
                                sentPubKey = true
                                val pubPayload = buildAdbPublicKeyPayload()
                                writePacket(out, A_AUTH, AUTH_RSAPUBLICKEY, 0, pubPayload)
                            } else {
                                throw IllegalStateException("ADB authorization rejected by device")
                            }
                        }
                    }
                    else -> throw IllegalStateException("Unexpected ADB command during handshake: 0x${pkt.command.toString(16)}")
                }
            }
        }
    }

    private fun signToken(token: ByteArray): ByteArray {
        val priv = keyPair.private as RSAPrivateKey
        val cipher = Cipher.getInstance("RSA/ECB/PKCS1Padding")
        cipher.init(Cipher.ENCRYPT_MODE, priv)
        return cipher.doFinal(SHA1_PREFIX + token)
    }

    private fun buildAdbPublicKeyPayload(): ByteArray {
        val pub = keyPair.public as RSAPublicKey
        val n = pub.modulus
        val words = 64 // 2048-bit key
        val r32 = BigInteger.ONE.shiftLeft(32)
        val n0inv = r32.subtract(n.modInverse(r32)).toLong().toInt()
        val r = BigInteger.ONE.shiftLeft(words * 32)
        val rr = r.multiply(r).mod(n)

        val bb = ByteBuffer.allocate(524).order(ByteOrder.LITTLE_ENDIAN)
        bb.putInt(words)
        bb.putInt(n0inv)
        val mask = BigInteger.valueOf(0xFFFFFFFFL)
        for (i in 0 until words) {
            bb.putInt(n.shiftRight(i * 32).and(mask).toLong().toInt())
        }
        for (i in 0 until words) {
            bb.putInt(rr.shiftRight(i * 32).and(mask).toLong().toInt())
        }
        bb.putInt(pub.publicExponent.toInt())

        val b64 = Base64.encodeToString(bb.array(), Base64.NO_WRAP)
        return "$b64 gema@android\u0000".toByteArray(Charsets.UTF_8)
    }

    private fun writePacket(out: OutputStream, cmd: Int, arg0: Int, arg1: Int, payload: ByteArray) {
        var checksum = 0L
        for (b in payload) {
            checksum += (b.toInt() and 0xFF)
        }
        val header = ByteBuffer.allocate(24).order(ByteOrder.LITTLE_ENDIAN).apply {
            putInt(cmd)
            putInt(arg0)
            putInt(arg1)
            putInt(payload.size)
            putInt((checksum and 0xFFFFFFFFL).toInt())
            putInt(cmd.inv())
        }.array()
        out.write(header)
        if (payload.isNotEmpty()) {
            out.write(payload)
        }
        out.flush()
    }

    private fun readPacket(inp: DataInputStream): AdbPacket {
        val headerBytes = ByteArray(24)
        inp.readFully(headerBytes)
        val bb = ByteBuffer.wrap(headerBytes).order(ByteOrder.LITTLE_ENDIAN)
        val cmd = bb.int
        val arg0 = bb.int
        val arg1 = bb.int
        val len = bb.int
        bb.int // checksum
        bb.int // magic
        val payload = if (len > 0) {
            ByteArray(len).also { inp.readFully(it) }
        } else {
            ByteArray(0)
        }
        return AdbPacket(cmd, arg0, arg1, payload)
    }
}
