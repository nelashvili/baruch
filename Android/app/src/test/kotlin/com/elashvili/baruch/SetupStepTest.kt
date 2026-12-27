package com.elashvili.baruch

import org.junit.Assert.assertEquals
import org.junit.Test

class SetupStepTest {
    private fun next(begun: Boolean = true, developer: Boolean = true, paired: Boolean = true, wifi: Boolean = true, key: Boolean = true, models: Boolean = true) =
        SetupStep.next(begun, developer, paired, wifi, key, models)

    @Test fun aNewPhoneGoesThroughEveryStepInOrder() {
        assertEquals(SetupStep.WELCOME, next(false, false, false, false, false, false))
        assertEquals(SetupStep.DEVELOPER, next(true, false, false, false, false, false))
        assertEquals(SetupStep.WIFI, next(true, true, false, false, false, false))
        assertEquals(SetupStep.CONNECT, next(true, true, false, true, false, false))
        assertEquals(SetupStep.KEY, next(true, true, true, true, false, false))
        assertEquals(SetupStep.MODELS, next(true, true, true, true, true, false))
        assertEquals(null, next())
    }
    @Test fun developerOptionsTurnedOffLaterAreAskedForAgain() = assertEquals(SetupStep.DEVELOPER, next(developer = false))
    @Test fun aPhoneSetUpBeforeThisScreenExistedSkipsIt() = assertEquals(null, next(begun = false))
    @Test fun pairedNeedsNoWifi() = assertEquals(null, next(wifi = false))
}
