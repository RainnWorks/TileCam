package works.rainn.tilecam.data

import android.content.Context
import android.content.SharedPreferences
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import org.json.JSONArray
import org.json.JSONObject

/**
 * Everything TileCam remembers, in SharedPreferences, exposed as Compose state.
 * Same keys and defaults as the Apple app's UserDefaults.
 */
class Settings(context: Context) {
    private val prefs: SharedPreferences =
        context.getSharedPreferences("tilecam", Context.MODE_PRIVATE)

    var serverUrl by pref("serverURL", "")
    var keepScreenAwake by pref("keepScreenAwake", true)
    var videoDimmingEnabled by pref("videoDimmingEnabled", false)
    var videoDimmingAmount by pref("videoDimmingAmount", 0.3f)
    var backgroundAudioEnabled by pref("backgroundAudioEnabled", false)
    var isGlobalAudioEnabled by pref("isGlobalAudioEnabled", true)

    var selectedStreams: List<String> by mutableStateOf(loadList("selectedStreamNames"))
        private set
    var mutedStreams: Set<String> by mutableStateOf(loadList("mutedStreamNames").toSet())
        private set

    fun setSelected(names: List<String>) {
        selectedStreams = names.distinct()
        prefs.edit().putString("selectedStreamNames", JSONArray(selectedStreams).toString()).apply()
    }

    fun isStreamAudible(name: String) = isGlobalAudioEnabled && name !in mutedStreams

    fun toggleMute(name: String) {
        mutedStreams = if (name in mutedStreams) mutedStreams - name else mutedStreams + name
        prefs.edit().putString("mutedStreamNames", JSONArray(mutedStreams.toList()).toString()).apply()
    }

    fun loadViewState(name: String): StreamViewState = viewStates()[name]?.sanitized() ?: StreamViewState()

    fun saveViewState(name: String, state: StreamViewState) {
        val all = viewStates().toMutableMap()
        all[name] = state
        prefs.edit().putString("streamViewStates", encodeViewStates(all)).apply()
    }

    private fun viewStates(): Map<String, StreamViewState> =
        decodeViewStates(prefs.getString("streamViewStates", null))

    private fun loadList(key: String): List<String> = try {
        val arr = JSONArray(prefs.getString(key, "[]"))
        List(arr.length()) { arr.getString(it) }
    } catch (_: Exception) {
        emptyList()
    }

    private fun <T> pref(key: String, default: T) = PrefDelegate(key, default)

    inner class PrefDelegate<T>(private val key: String, default: T) {
        @Suppress("UNCHECKED_CAST")
        private var state = mutableStateOf(
            when (default) {
                is String -> prefs.getString(key, default) as T
                is Boolean -> prefs.getBoolean(key, default) as T
                is Float -> prefs.getFloat(key, default) as T
                else -> default
            }
        )

        operator fun getValue(thisRef: Any?, property: kotlin.reflect.KProperty<*>): T = state.value

        operator fun setValue(thisRef: Any?, property: kotlin.reflect.KProperty<*>, value: T) {
            state.value = value
            prefs.edit().apply {
                when (value) {
                    is String -> putString(key, value)
                    is Boolean -> putBoolean(key, value)
                    is Float -> putFloat(key, value)
                }
            }.apply()
        }
    }

    companion object {
        fun encodeViewStates(all: Map<String, StreamViewState>): String {
            val obj = JSONObject()
            for ((k, v) in all) {
                obj.put(k, JSONObject().put("zoom", v.zoom).put("panX", v.panX).put("panY", v.panY))
            }
            return obj.toString()
        }

        fun decodeViewStates(json: String?): Map<String, StreamViewState> {
            if (json.isNullOrEmpty()) return emptyMap()
            return try {
                val obj = JSONObject(json)
                obj.keys().asSequence().associateWith { k ->
                    val o = obj.getJSONObject(k)
                    StreamViewState(o.optDouble("zoom", 1.0), o.optDouble("panX", 0.0), o.optDouble("panY", 0.0))
                }
            } catch (_: Exception) {
                emptyMap()
            }
        }
    }
}
