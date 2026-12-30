package com.elashvili.baruch

import com.elashvili.baruch.Baruch.InCall
import org.junit.Assert.assertEquals
import org.junit.Test

class InCallTest {
    /** Settings can be opened during a call, such as to add a key. */
    @Test fun aCallKeepsItsOwnSwitchesWhenSettingsChange() {
        val own = InCall(isProactive = false, looksThingsUp = true, searchesWeb = false)
        val settings = InCall(isProactive = true, looksThingsUp = true, searchesWeb = true)
        assertEquals(own, own.after(settings, isOn = true))
        assertEquals(settings, own.after(settings, isOn = false))
    }
}
