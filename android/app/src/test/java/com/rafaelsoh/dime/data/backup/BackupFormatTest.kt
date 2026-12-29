package com.rafaelsoh.dime.data.backup

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.Instant

class BackupFormatTest {
    // Shaped like Swift's JSONEncoder output for BackupFile version 3: dates as seconds since 2001,
    // upper-case UUIDs, nil optionals left out.
    private val iosBackup = """
        {"version":3,"createdAt":786240000.5,"mainCurrency":"SGD",
         "categories":[{"ref":"6F9619FF-8B86-D011-B42D-00C04FC964FF","id":"6F9619FF-8B86-D011-B42D-00C04FC964FF",
           "name":"Food","emoji":"🍔","colour":"#279AF4","income":false,"order":0,"dateCreated":700000000}],
         "transactions":[{"id":"A1B2C3D4-0000-0000-0000-000000000001","note":"Filet o' Fish","amount":5.99,
           "date":786240000,"day":786211200,"month":785635200,"income":false,"onceRecurring":false,
           "recurringType":0,"recurringCoefficient":0,"categoryRef":"6F9619FF-8B86-D011-B42D-00C04FC964FF",
           "currencyCode":"SGD","transferID":"B1B2C3D4-0000-0000-0000-000000000009"}],
         "budgets":[],"mainBudgets":[{"amount":300,"green":true,"type":2}],"templates":[],
         "accounts":[{"ref":"C0000000-0000-0000-0000-000000000001","name":"Cash","order":0,"symbol":"banknote"}]}
    """.trimIndent()

    @Test
    fun decodesAnIosBackup() {
        val file = BackupJson.decode(iosBackup)

        assertEquals(3, file.version)
        // 786240000 seconds after 2001-01-01 is 2025-12-01T00:00:00Z.
        assertEquals(Instant.parse("2025-12-01T00:00:00.500Z"), file.createdAt)
        assertEquals("SGD", file.mainCurrency)

        val transaction = file.transactions.single()
        assertEquals(5.99, transaction.amount, 0.0)
        assertEquals(Instant.parse("2025-12-01T00:00:00Z"), transaction.date)
        assertEquals("B1B2C3D4-0000-0000-0000-000000000009", transaction.transferId)
        assertNull(transaction.accountRef)

        assertEquals("Food", file.categories.single().name)
        assertTrue(file.mainBudgets.single().green)
        assertNull(file.mainBudgets.single().rolloverEnabled)
        assertEquals("Cash", file.accounts!!.single().name)
    }

    @Test
    fun backupsWithoutAccountsStillDecode() {
        val v2 = """{"version":2,"createdAt":0,"categories":[],"transactions":[],"budgets":[],"mainBudgets":[],"templates":[]}"""
        val file = BackupJson.decode(v2)
        assertNull(file.accounts)
        assertEquals(Instant.parse("2001-01-01T00:00:00Z"), file.createdAt)
    }

    @Test
    fun roundTripsAndLeavesNullsOutLikeSwift() {
        val file = BackupJson.decode(iosBackup)
        val text = BackupJson.encode(file)

        assertEquals(file, BackupJson.decode(text))
        // Swift's encoder omits nil optionals; iOS decodes either way, but match it anyway.
        assertFalse(text.contains("null"))
        // The key Swift uses, not the Kotlin property name.
        assertTrue(text.contains("\"transferID\""))
    }

    @Test(expected = NewerVersionException::class)
    fun refusesBackupsFromANewerVersion() {
        BackupJson.decode("""{"version":99,"createdAt":0,"categories":[],"transactions":[],"budgets":[],"mainBudgets":[],"templates":[]}""")
    }

    @Test
    fun readsAVersionFiveBackupAndLeavesItsGroupsOut() {
        val file = BackupJson.decode(
            """{"version":5,"createdAt":0,"categories":[{"ref":"C1","id":"C1","name":"Food","emoji":"🍜","colour":"#FF0000","income":false,"order":0}],""" +
                """"transactions":[],"budgets":[],"mainBudgets":[],"templates":[],""" +
                """"groups":[{"id":"G1","name":"Eating","income":false,"memberRefs":["C1"],"budget":{"amount":300,"type":3,"rolloverEnabled":false,"rolloverBalance":0}}]}"""
        )
        assertEquals(5, file.version)
        assertEquals(listOf("Food"), file.categories.map { it.name })
    }

    @Test
    fun namesFilesLikeIos() {
        assertEquals("backup-1764547200-42.json", BackupJson.fileName(Instant.parse("2025-12-01T00:00:00Z"), 42))
    }
}
