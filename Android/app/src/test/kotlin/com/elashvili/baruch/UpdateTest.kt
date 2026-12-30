package com.elashvili.baruch

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class UpdateTest {
    private val hash = "a".repeat(64)
    private fun release(vararg files: String, digest: String? = "sha256:$hash", draft: Boolean = false, prerelease: Boolean = false) = JSONObject().put("draft", draft).put("prerelease", prerelease)
        .put("assets", JSONArray(files.map { JSONObject().put("name", it).put("browser_download_url", "https://example.com/$it").put("digest", digest ?: JSONObject.NULL) }))
    private fun newest(vararg releases: JSONObject) = Release.newest(JSONArray(releases.toList()).toString(), "0.3")?.version

    @Test fun versionsCompareByNumber() {
        assertTrue(Release.compare("0.10", "0.9") > 0)
        assertTrue(Release.compare("0.3", "0.3.1") < 0)
        assertEquals(0, Release.compare("0.3", "0.3.0"))
    }
    @Test fun theHighestForAndroidIsTaken() = assertEquals("0.10",
        newest(release("Baruch-0.11-update.zip", "Baruch-0.11.apk"), release("Baruch-0.4-update.apk"), release("Baruch-0.10.apk", "Baruch-0.10-update.apk")))
    @Test fun itNeverInstallsUnderSomeone() {
        fun may(automatic: Boolean = true, front: Boolean = false, draft: Boolean = false, unsaved: Boolean = false, call: Boolean = false, asked: Boolean = false) = Updater.mayInstallQuietly(automatic, front, draft, unsaved, call, asked)
        assertTrue(may())
        assertTrue(listOf(may(automatic = false), may(front = true), may(draft = true), may(unsaved = true), may(call = true), may(asked = true)).none { it })
    }
    @Test fun workInProgressAndNoWifiStandInTheWay() {
        assertEquals(null, Updater.obstacle(isWorking = false, isFetchingModels = false, hasWifi = true))
        assertTrue(listOf(Updater.obstacle(true, false, true), Updater.obstacle(false, true, true), Updater.obstacle(false, false, false)).none { it == null })
    }
    @Test fun whatIsNoUpdateIsSkipped() {
        assertEquals(null, newest(release("Baruch-0.3-update.apk", "Baruch-0.2-update.apk", "Baruch-0.4-beta-update.apk")))
        assertEquals(null, newest(release("Baruch-0.4-update.apk", draft = true), release("Baruch-0.4-update.apk", prerelease = true)))
        assertEquals(null, newest(release("Baruch-0.4-update.apk", digest = null)))
        assertEquals(null, newest())
    }
}
