package com.clipshare.app

import org.junit.Assert.assertEquals
import org.junit.Test

class MediaPositionTest {
    @Test fun playingTimelineAdvancesAtPlaybackRateAndClampsToDuration() {
        val state=MediaState(playing=true,currentTime=20.0,duration=60.0,playbackRate=1.5,receivedAt=1000)
        assertEquals(23.0,mediaPosition(state,3000),0.001)
        assertEquals(60.0,mediaPosition(state,100000),0.001)
    }
    @Test fun pausedTimelineDoesNotAdvanceOrBecomeNegative() {
        assertEquals(20.0,mediaPosition(MediaState(playing=false,currentTime=20.0,duration=60.0,receivedAt=1000),3000),0.001)
        assertEquals(0.0,mediaPosition(MediaState(currentTime=-1.0,duration=60.0),0),0.001)
    }
}
