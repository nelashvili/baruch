package com.elashvili.baruch

import org.junit.Assert.assertEquals
import org.junit.Test

class SpeechTextTest {
    @Test fun moneyGetsItsSpace() {
        assertEquals("the invoice is $340, or $5.50", spaced("the invoice is$340, or $5.50"))
        assertEquals("US $5", spaced("US $5"))
    }
}
