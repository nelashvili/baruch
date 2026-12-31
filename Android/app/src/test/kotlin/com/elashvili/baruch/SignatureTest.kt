package com.elashvili.baruch

import org.junit.Assert.assertEquals
import org.junit.Test

class SignatureTest {
    private val hebrew = "<meta charset=\"utf-8\"><div dir=\"rtl\"><h2>שיחה</h2><p>סיכום</p></div>"

    @Test fun sentNotesSayWhereTheyComeFrom() {
        assertEquals("Review\n\nAll agreed.\n\nScribed by Baruch: https://github.com/nelashvili/baruch\n", Signature.text("Review\n\nAll agreed.\n", isPrivate = false))
        assertEquals("<meta charset=\"utf-8\"><div dir=\"rtl\"><h2>שיחה</h2><p>סיכום</p><p><a href=\"https://github.com/nelashvili/baruch\">Scribed by Baruch</a></p></div>", Signature.html(hebrew, isPrivate = false))
    }

    @Test fun thoseOfPrivateCallsDont() {
        assertEquals("Review\n", Signature.text("Review\n", isPrivate = true))
        assertEquals(hebrew, Signature.html(hebrew, isPrivate = true))
    }
}
