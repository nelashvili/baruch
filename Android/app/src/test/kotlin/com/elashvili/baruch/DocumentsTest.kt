package com.elashvili.baruch

import org.junit.Assert.assertEquals
import org.junit.Test

class DocumentsTest {
    @Test fun rtf() {
        val hebrew = "\\'f9\\'ec\\'e5\\'ed"
        val text = Documents.rtf("{\\rtf1\\ansi\\ansicpg1255{\\fonttbl{\\f0 Arial;}}{\\*\\generator Word;}\\f0 Price: \\b 14\\b0  dollars\\par $hebrew \\u1488?\\{x\\}\\par}".toByteArray(Charsets.ISO_8859_1))
        assertEquals("Price: 14 dollars\nשלום א{x}\n", text)
    }
}
