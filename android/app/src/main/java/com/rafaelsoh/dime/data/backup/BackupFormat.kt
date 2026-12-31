package com.rafaelsoh.dime.data.backup

import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.Json
import java.time.Instant

/*
 * The iOS backup file (app/dime/Data/Backups.swift, BackupFile), byte-compatible both ways, so a backup
 * moves people from iPhone to Android. Swift's JSONEncoder defaults apply:
 *  - dates are seconds since 2001-01-01T00:00:00Z (Apple's reference date) as a JSON number;
 *  - UUIDs are upper-case strings;
 *  - nil optionals are left out.
 * Field names and optionality must match the Swift Codable structs exactly.
 */

/** 2 added Transaction.currencyCode. 3 added accounts, transfers and budget account scopes. 4 added Account.currencyCode. */
const val BACKUP_CURRENT_VERSION = 4

/**
 * 5 added iOS category groups and their budgets. Android has no groups yet, so it reads a version 5 backup for
 * everything else it holds and leaves the groups out. It still writes version 4.
 */
const val BACKUP_READABLE_VERSION = 6

/** 6 added when repeats end. It's only written when one does, so other backups still open in older versions. */
const val BACKUP_REPEAT_ENDS_VERSION = 6

/** Apple's reference date, 2001-01-01T00:00:00Z, in Unix seconds. */
private const val APPLE_REFERENCE_EPOCH_SECONDS = 978_307_200L

object AppleDateSerializer : KSerializer<Instant> {
    override val descriptor = PrimitiveSerialDescriptor("AppleDate", PrimitiveKind.DOUBLE)

    override fun serialize(encoder: Encoder, value: Instant) {
        val seconds = value.epochSecond - APPLE_REFERENCE_EPOCH_SECONDS
        encoder.encodeDouble(seconds + value.nano / 1_000_000_000.0)
    }

    override fun deserialize(decoder: Decoder): Instant {
        val interval = decoder.decodeDouble()
        val whole = Math.floor(interval).toLong()
        val nanos = ((interval - whole) * 1_000_000_000.0).toLong()
        return Instant.ofEpochSecond(APPLE_REFERENCE_EPOCH_SECONDS + whole, nanos)
    }
}

typealias AppleDate = @Serializable(with = AppleDateSerializer::class) Instant

@Serializable
data class BackupFile(
    val version: Int = BACKUP_CURRENT_VERSION,
    val createdAt: AppleDate,
    /** What a transaction without a currency was in when this was written. */
    val mainCurrency: String? = null,
    val categories: List<CategoryRecord>,
    val transactions: List<TransactionRecord>,
    val budgets: List<BudgetRecord>,
    val mainBudgets: List<MainBudgetRecord>,
    val templates: List<TemplateRecord>,
    /** Missing from backups made before accounts; everything in those is in Main. */
    val accounts: List<AccountRecord>? = null,
    val mainAccountName: String? = null,
    val mainAccountSymbol: String? = null,
)

@Serializable
data class AccountRecord(
    val ref: String,
    val id: String? = null,
    val name: String? = null,
    val order: Long,
    val dateCreated: AppleDate? = null,
    val symbol: String? = null,
    val kind: Int? = null,
    val targetAmount: Double? = null,
    val targetDate: AppleDate? = null,
    val repeatsMonthly: Boolean? = null,
    val startingBalance: Double? = null,
    val interestRate: Double? = null,
    val paymentAmount: Double? = null,
    val closedAt: AppleDate? = null,
    /** Since version 4. Missing means the backup's main currency. */
    val currencyCode: String? = null,
)

@Serializable
data class CategoryRecord(
    val ref: String,
    val id: String? = null,
    val name: String? = null,
    val emoji: String? = null,
    val colour: String? = null,
    val income: Boolean,
    val order: Long,
    val dateCreated: AppleDate? = null,
)

@Serializable
data class TransactionRecord(
    val id: String? = null,
    val note: String? = null,
    val amount: Double,
    val date: AppleDate? = null,
    val day: AppleDate? = null,
    val month: AppleDate? = null,
    val income: Boolean,
    val onceRecurring: Boolean,
    val recurringType: Int,
    val recurringCoefficient: Int,
    val categoryRef: String? = null,
    val currencyCode: String? = null,
    /** Null for Main. */
    val accountRef: String? = null,
    @SerialName("transferID") val transferId: String? = null,
    @SerialName("splitID") val splitId: String? = null,
    /** The last moment of the repeat's last day. */
    val recurrenceEnd: AppleDate? = null,
    /** The day of the month a monthly repeat is meant for, once a short month has cut it. */
    val recurrenceDay: Int? = null,
)

@Serializable
data class BudgetRecord(
    val id: String? = null,
    val amount: Double,
    val dateCreated: AppleDate? = null,
    val green: Boolean,
    val startDate: AppleDate? = null,
    val type: Int,
    val categoryRef: String? = null,
    val rolloverEnabled: Boolean? = null,
    val rolloverAnchor: AppleDate? = null,
    val rolloverBalance: Double? = null,
    val accountScope: String? = null,
)

@Serializable
data class MainBudgetRecord(
    val amount: Double,
    val dateCreated: AppleDate? = null,
    val green: Boolean,
    val startDate: AppleDate? = null,
    val type: Int,
    val rolloverEnabled: Boolean? = null,
    val rolloverAnchor: AppleDate? = null,
    val rolloverBalance: Double? = null,
    val accountScope: String? = null,
)

@Serializable
data class TemplateRecord(
    val id: String? = null,
    val amount: Double,
    val income: Boolean,
    val note: String? = null,
    val order: Int,
    val recurringCoefficient: Int,
    val recurringType: Int,
    val categoryRef: String? = null,
    val currencyCode: String? = null,
    val accountRef: String? = null,
)

object BackupJson {
    val json = Json {
        // Swift leaves nil optionals out; a newer iOS version may add fields this one doesn't know.
        explicitNulls = false
        encodeDefaults = true
        ignoreUnknownKeys = true
    }

    fun encode(file: BackupFile): String = json.encodeToString(BackupFile.serializer(), file)

    /** Throws [NewerVersionException] for a backup from a newer app, whose extra fields would be lost. */
    fun decode(text: String): BackupFile {
        val file = json.decodeFromString(BackupFile.serializer(), text)
        if (file.version > BACKUP_READABLE_VERSION) throw NewerVersionException(file.version)
        return file
    }

    /** iOS names backups `backup-<unix seconds>-<transaction count>.json` so listing never reads them. */
    fun fileName(createdAt: Instant, transactionCount: Int) =
        "backup-${createdAt.epochSecond}-$transactionCount.json"
}

class NewerVersionException(val version: Int) : Exception("Backup version $version is newer than this app supports")
