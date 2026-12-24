package works.rainn.tilecam.data

import android.util.Log
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder

private const val TAG = "Go2RTC"

class Go2RtcException(message: String) : IOException(message)

/** The go2rtc HTTP API that TileCam uses, the same calls as the Apple app's Go2RTCService. */
class Go2RtcService(val baseUrl: String) {

    /** GET /api/streams: the camera names, sorted. */
    suspend fun fetchStreams(): List<String> = withContext(Dispatchers.IO) {
        val conn = open("api/streams")
        try {
            val code = conn.responseCode
            if (code !in 200..299) throw Go2RtcException("Could not reach go2rtc server")
            parseStreamNames(conn.inputStream.bufferedReader().readText())
        } catch (e: Go2RtcException) {
            throw e
        } catch (e: Exception) {
            Log.w(TAG, "fetchStreams failed: $e")
            throw Go2RtcException("Could not reach go2rtc server")
        } finally {
            conn.disconnect()
        }
    }

    /** POST /api/webrtc?src=NAME with an SDP offer; go2rtc answers with its SDP. */
    suspend fun negotiateWebRtc(streamName: String, offerSdp: String): String = withContext(Dispatchers.IO) {
        val conn = open("api/webrtc?src=" + URLEncoder.encode(streamName, "UTF-8"))
        try {
            conn.requestMethod = "POST"
            conn.doOutput = true
            conn.setRequestProperty("Content-Type", "application/sdp")
            conn.outputStream.use { it.write(offerSdp.toByteArray()) }
            val code = conn.responseCode
            if (code !in 200..299) {
                val body = conn.errorStream?.bufferedReader()?.readText().orEmpty()
                Log.w(TAG, "negotiate $streamName: HTTP $code $body")
                throw Go2RtcException("Stream negotiation failed")
            }
            conn.inputStream.bufferedReader().readText()
        } finally {
            conn.disconnect()
        }
    }

    private fun open(path: String): HttpURLConnection {
        val conn = URL("$baseUrl/$path").openConnection() as HttpURLConnection
        conn.connectTimeout = 10_000
        conn.readTimeout = 10_000
        return conn
    }

    companion object {
        /** go2rtc returns an object keyed by stream name. */
        fun parseStreamNames(json: String): List<String> {
            val obj = JSONObject(json)
            return obj.keys().asSequence().toList().sorted()
        }
    }
}
