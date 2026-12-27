package app.grove.core

import java.net.InetAddress
import java.net.URLDecoder
import java.net.URLEncoder
import java.security.GeneralSecurityException
import java.security.SecureRandom
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

private val random = SecureRandom()
private val encoder = Base64.getUrlEncoder().withoutPadding()
private val BASE64URL = Regex("[A-Za-z0-9_-]*")

fun base64url(b: ByteArray): String = encoder.encodeToString(b)
fun unbase64url(s: String): ByteArray {
    require(BASE64URL.matches(s)) { "not base64url" }
    return Base64.getUrlDecoder().decode(s)
}
fun hex(b: ByteArray): String = b.joinToString("") { "%02x".format(java.util.Locale.ROOT, it) }
fun randomBytes(n: Int): ByteArray = ByteArray(n).also(random::nextBytes)
fun newDeviceId(): String = hex(randomBytes(4))

private fun hmac(key: ByteArray, data: ByteArray): ByteArray =
    Mac.getInstance("HmacSHA256").run {
        init(SecretKeySpec(key, "HmacSHA256"))
        doFinal(data)
    }

/** HKDF-SHA256 with an empty salt; every output here fits in one block. */
internal fun hkdf(secret: ByteArray, info: String, size: Int): ByteArray {
    val prk = hmac(ByteArray(32), secret)
    return hmac(prk, info.toByteArray() + 1).copyOf(size)
}

/** Everything derived from the shared secret. */
class Keys(secret: ByteArray) {
    init {
        require(secret.size == 32) { "the secret must be 32 bytes" }
    }

    val space: String = hex(hkdf(secret, "grove/space", 16))
    private val enc = SecretKeySpec(hkdf(secret, "grove/enc", 32), "AES")

    /** How the Mac names itself on the network, without giving the space away in full. */
    val beacon: String get() = space.take(16)

    fun seal(plain: String, aad: String, nonce: ByteArray = randomBytes(NONCE)): String {
        val c = Cipher.getInstance(AES)
        c.init(Cipher.ENCRYPT_MODE, enc, GCMParameterSpec(128, nonce))
        c.updateAAD(aad.toByteArray())
        return base64url(nonce + c.doFinal(plain.toByteArray()))
    }

    /** Null when the text was not written with this secret for this purpose. */
    fun open(data: String, aad: String): String? = try {
        val b = unbase64url(data)
        require(b.size >= NONCE + TAG) { "too short" }
        val c = Cipher.getInstance(AES)
        c.init(Cipher.DECRYPT_MODE, enc, GCMParameterSpec(128, b, 0, NONCE))
        c.updateAAD(aad.toByteArray())
        String(c.doFinal(b, NONCE, b.size - NONCE))
    } catch (_: GeneralSecurityException) {
        null
    } catch (_: IllegalArgumentException) {
        null
    }

    private companion object {
        const val AES = "AES/GCM/NoPadding"
        const val NONCE = 12
        const val TAG = 16
    }
}

/** What the QR code carries. [hosts] and [port] are only hints; Bonjour knows better. */
class PairLink(val secret: ByteArray, val hosts: List<String>, val port: Int?, val name: String) {

    fun toUri(): String = buildString {
        append("grove://pair?v=2&s=").append(base64url(secret))
        if (hosts.isNotEmpty()) append("&h=").append(hosts.joinToString(","))
        if (port != null) append("&p=").append(port)
        if (name.isNotEmpty()) append("&n=").append(percent(name))
    }

    companion object {
        private val LINK = Regex("^grove://pair/?\\?(.*)$", RegexOption.IGNORE_CASE)
        private val HIDDEN = Regex("[\\u0000-\\u001f\\u007f-\\u009f\\u200e\\u200f\\u202a-\\u202e\\u2066-\\u2069]")

        /** Null when the link is not ours. Bad hints are dropped, because the network finds the Mac anyway. */
        fun parse(text: String): PairLink? {
            val query = LINK.find(text.trim())?.groupValues?.get(1) ?: return null
            return try {
                val q = HashMap<String, String>()
                for (part in query.split("&")) {
                    if (part.indexOf('=') < 1) continue
                    val value = URLDecoder.decode(part.substringAfter("=").replace("+", "%2B"), "UTF-8")
                    if (q.put(part.substringBefore("="), value) != null) return null
                }
                val secret = unbase64url(q["s"].orEmpty())
                if (q["v"] != "2" || secret.size != 32) return null
                PairLink(
                    secret,
                    q["h"].orEmpty().split(",").filter { nearbyAddress(it) != null }.take(8),
                    q["p"]?.toIntOrNull()?.takeIf { it in 1..65535 },
                    cleanName(q["n"].orEmpty()),
                )
            } catch (_: IllegalArgumentException) {
                null
            }
        }

        /** A name must not be able to disguise the question it is shown in. */
        private fun cleanName(s: String): String {
            val plain = s.replace(HIDDEN, "").trim()
            return plain.substring(0, plain.offsetByCodePoints(0, minOf(64, plain.codePointCount(0, plain.length)))).trim().ifEmpty { "Mac" }
        }

        private fun percent(s: String) = URLEncoder.encode(s, "UTF-8").replace("+", "%20").replace("*", "%2A").replace("%7E", "~")
    }
}

private val DOTTED = Regex("""(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})""")

/** An IPv4 address on a local network, read without asking any name server. */
fun nearbyAddress(text: String): InetAddress? {
    val parts = DOTTED.matchEntire(text)?.groupValues?.drop(1) ?: return null
    if (parts.any { it.toInt() > 255 || it != it.toInt().toString() }) return null
    return InetAddress.getByAddress(ByteArray(4) { parts[it].toInt().toByte() }).takeIf(::isNearby)
}
