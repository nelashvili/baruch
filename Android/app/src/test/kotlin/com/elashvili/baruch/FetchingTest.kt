package com.elashvili.baruch

import java.io.EOFException
import java.io.FileNotFoundException
import java.io.IOException
import java.net.ConnectException
import java.net.ProtocolException
import java.net.SocketException
import java.net.SocketTimeoutException
import java.net.UnknownHostException
import javax.net.ssl.SSLException
import javax.net.ssl.SSLHandshakeException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** When a download of the speech models goes on by itself. */
class FetchingTest {
    @Test fun aLostConnectionIsTriedAgain() {
        for (e in listOf(UnknownHostException(), ConnectException(), SocketException("Connection reset"), SocketTimeoutException(), SSLException("Read error"), SSLHandshakeException("Connection closed"),
            ProtocolException("unexpected end of stream"), EOFException(), IOException("unexpected end of stream on a connection", EOFException()))) assertTrue("$e", Fetching.isOffline(e) && Fetching.mayPass(e))
    }

    @Test fun aBusyServerIsTriedAgain() {
        for (status in listOf(408, 429, 500, 502, 503)) assertTrue("$status", Fetching.mayPass(Fetching.refused(status)))
        for (status in listOf(401, 403, 404, 410, 416)) assertFalse("$status", Fetching.mayPass(Fetching.refused(status)))
        assertFalse(Fetching.isOffline(Fetching.refused(503)))  // The user is told what it is.
    }

    @Test fun whatTheUserHasToSeeToIsNot() {
        for (e in listOf(Failed("Full.", UsageCode.NO_SPACE), Failed("Damaged.", UsageCode.DAMAGED), Failed("Not prepared.", UsageCode.HEBREW_NOT_PREPARED), IOException("write failed: ENOSPC"),
            FileNotFoundException(), IOException("It was stopped."))) assertFalse("$e", Fetching.mayPass(e))
    }

    @Test fun onlyWhatWasAskedForGoesOnAndOnlyOnce() {
        assertTrue(Fetching.goesOn("wifi", wasTried = false, isWorking = false) && Fetching.goesOn("any", wasTried = false, isWorking = false))
        assertFalse(Fetching.goesOn("", wasTried = false, isWorking = false))
        assertFalse(Fetching.goesOn("wifi", wasTried = true, isWorking = false))
        assertFalse(Fetching.goesOn("wifi", wasTried = false, isWorking = true))  // During a call.
    }

    @Test fun theChoiceOfTheNetworkStaysWhenBaruchEnds() {
        val saved = mutableMapOf<String, Any?>()
        assertEquals("", Choices(FakePreferences(saved)).fetchesModels)  // Also for whoever has half a model from an earlier version.
        Choices(FakePreferences(saved)).fetchesModels = "any"
        assertEquals("any", Choices(FakePreferences(saved)).fetchesModels)
        assertEquals("any", saved["fetchesModels"])  // The name that AfterRestart reads.
    }
}
