package com.elashvili.baruch

import org.junit.Assert.assertEquals
import org.junit.Test

class CallEndTest {
    @Test fun endsAWhileAfterTheCallDoes() {
        val end = CallEnd()
        end.update(false, 0); end.update(false, 60_000)
        assertEquals("Before a call there is none to end", null, end.endsAt)
        end.update(true, 61_000); end.update(false, 70_000); end.update(false, 71_000)
        assertEquals(null, end.endsAt)
        end.update(false, 72_000); end.update(false, 75_000)
        assertEquals(82_000L, end.endsAt)
    }
    @Test fun aCallThatComesBackGoesOn() {
        val end = CallEnd()
        end.update(true, 0); end.update(false, 1_000); end.update(false, 4_000); end.update(true, 5_000)
        assertEquals(null, end.endsAt)
    }
    @Test fun keepListeningHoldsUntilTheNextCallEnds() {
        val end = CallEnd()
        end.update(true, 0); end.update(false, 1_000); end.update(false, 4_000); end.keepListening(); end.update(false, 60_000)
        assertEquals(null, end.endsAt)
        end.update(true, 61_000); end.update(false, 62_000); end.update(false, 65_000)
        assertEquals(75_000L, end.endsAt)
    }
}
