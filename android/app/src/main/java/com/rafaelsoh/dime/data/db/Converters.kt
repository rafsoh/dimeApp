package com.rafaelsoh.dime.data.db

import java.time.LocalDate
import androidx.room.TypeConverter
import java.math.BigDecimal
import java.time.Instant

class Converters {
    @TypeConverter fun instant(value: Long?): Instant? = value?.let(Instant::ofEpochMilli)
    @TypeConverter fun epochMillis(value: Instant?): Long? = value?.toEpochMilli()

    @TypeConverter fun day(value: Long?): LocalDate? = value?.let(LocalDate::ofEpochDay)
    @TypeConverter fun epochDay(value: LocalDate?): Long? = value?.toEpochDay()

    // Exact decimal text; SQLite would round a REAL. Normalised, so 5.9 and 5.90 are one value.
    @TypeConverter fun decimal(value: String?): BigDecimal? = value?.let { BigDecimal(it).normalized() }
    @TypeConverter fun text(value: BigDecimal?): String? = value?.normalized()?.toPlainString()

    @TypeConverter fun repeatUnit(raw: Int): RepeatUnit = RepeatUnit.fromRaw(raw) ?: RepeatUnit.Day
    @TypeConverter fun raw(unit: RepeatUnit): Int = unit.raw

    @TypeConverter fun accountKind(raw: Int): AccountKind = AccountKind.fromRaw(raw)
    @TypeConverter fun raw(kind: AccountKind): Int = kind.raw

    @TypeConverter fun budgetPeriod(raw: Int): BudgetPeriod = BudgetPeriod.fromRaw(raw)
    @TypeConverter fun raw(period: BudgetPeriod): Int = period.raw

    // Sorted and comma-separated, as iOS stores budget scopes.
    @TypeConverter fun scope(value: String?): Set<String>? =
        value?.split(',')?.map(String::trim)?.filter(String::isNotEmpty)?.toSet()?.takeIf { it.isNotEmpty() }
    @TypeConverter fun storage(scope: Set<String>?): String? =
        scope?.takeIf { it.isNotEmpty() }?.sorted()?.joinToString(",")
}
