package com.rafaelsoh.dime.data.db

import android.content.Context
import android.database.sqlite.SQLiteDatabase
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import java.io.File
import java.time.LocalDate

@RunWith(AndroidJUnit4::class)
@Config(sdk = [36])
class MigrationTest {
    /** Room checks every table against what it expects when it opens, so a wrong migration fails here. */
    @Test fun aRepeatFromVersion3GoesOnWithoutAnEnd() = runTest {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val file = context.getDatabasePath("version3.db").apply { parentFile?.mkdirs(); delete() }
        val schema = Json.parseToJsonElement(File("schemas/com.rafaelsoh.dime.data.db.DimeDatabase/3.json").readText()).jsonObject["database"]!!.jsonObject
        SQLiteDatabase.openOrCreateDatabase(file, null).use { old ->
            for (entity in schema["entities"]!!.jsonArray.map { it.jsonObject }) {
                val table = entity["tableName"]!!.jsonPrimitive.content
                fun run(sql: String) = old.execSQL(sql.replace("\${TABLE_NAME}", table))
                run(entity["createSql"]!!.jsonPrimitive.content)
                entity["indices"]?.jsonArray?.forEach { run(it.jsonObject["createSql"]!!.jsonPrimitive.content) }
            }
            schema["setupQueries"]!!.jsonArray.forEach { old.execSQL(it.jsonPrimitive.content) }
            old.execSQL("INSERT INTO accounts (id, name, symbol, sortOrder, createdAt, kind, targetAmount, repeatsMonthly, startingBalance, interestRate, paymentAmount) VALUES ('main', 'Main', 'wallet', 0, 0, 0, '0', 0, '0', '0', '0')")
            old.execSQL("INSERT INTO transactions (id, amount, currency, income, date, note, accountId, fromRepeat, repeat_unit, repeat_every) VALUES ('t', '10', 'SGD', 0, 0, 'Loan', 'main', 0, 3, 1)")
            old.version = 3
        }

        val db = DimeDatabase.build(context, name = "version3.db")
        try {
            assertEquals(Repeat(RepeatUnit.Month, 1), db.dao().transaction("t")!!.repeat)
            val ends = Repeat(RepeatUnit.Month, 1, LocalDate.parse("2026-01-31"), 31)
            db.dao().save(db.dao().transaction("t")!!.copy(repeat = ends))
            assertEquals(ends, db.dao().transaction("t")!!.repeat)
        } finally {
            db.close()
        }
    }
}
