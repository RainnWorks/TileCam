package works.rainn.tilecam.data

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class SerializationTest {
    @Test fun parsesTheGo2rtcStreamList() {
        val json = """{"tali_room":{"producers":[]},"kitchen":{"producers":[]},"living_room":null}"""
        assertEquals(listOf("kitchen", "living_room", "tali_room"), Go2RtcService.parseStreamNames(json))
        assertTrue(Go2RtcService.parseStreamNames("{}").isEmpty())
    }

    @Test fun viewStatesRoundTrip() {
        val all = mapOf("kitchen" to StreamViewState(2.5, -10.0, -20.0), "mia_room" to StreamViewState())
        assertEquals(all, Settings.decodeViewStates(Settings.encodeViewStates(all)))
        assertTrue(Settings.decodeViewStates("not json").isEmpty())
        assertTrue(Settings.decodeViewStates(null).isEmpty())
    }
}
