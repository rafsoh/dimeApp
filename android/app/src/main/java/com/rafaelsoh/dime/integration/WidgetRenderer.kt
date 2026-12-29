package com.rafaelsoh.dime.integration

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.res.Configuration
import android.graphics.drawable.Icon
import android.os.Build
import android.os.Bundle
import android.text.SpannableStringBuilder
import android.text.Spanned
import android.text.style.ForegroundColorSpan
import android.util.SizeF
import android.widget.RemoteViews
import androidx.annotation.DrawableRes
import androidx.annotation.RequiresApi
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import androidx.core.os.BundleCompat
import com.rafaelsoh.dime.DimeApplication
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.data.db.AccountKind
import com.rafaelsoh.dime.data.db.Budget
import com.rafaelsoh.dime.data.db.Category
import com.rafaelsoh.dime.data.db.QuickAdd
import com.rafaelsoh.dime.data.db.Snapshot
import com.rafaelsoh.dime.data.db.Transaction
import com.rafaelsoh.dime.data.prefs.Keys
import com.rafaelsoh.dime.data.prefs.SettingValues
import com.rafaelsoh.dime.domain.BudgetMoney
import com.rafaelsoh.dime.domain.BudgetSegment
import com.rafaelsoh.dime.domain.BudgetSnapshot
import com.rafaelsoh.dime.domain.BudgetStatus
import com.rafaelsoh.dime.domain.CategoryColours
import com.rafaelsoh.dime.domain.CategoryTotal
import com.rafaelsoh.dime.domain.CurrencyLayout
import com.rafaelsoh.dime.domain.Insights
import com.rafaelsoh.dime.domain.InsightsBucket
import com.rafaelsoh.dime.domain.InsightsFormatter
import com.rafaelsoh.dime.domain.InsightsTimeFrame
import com.rafaelsoh.dime.domain.LogTimeFrame
import com.rafaelsoh.dime.domain.Money
import com.rafaelsoh.dime.domain.PeriodSettings
import com.rafaelsoh.dime.domain.Periods
import com.rafaelsoh.dime.domain.SavingsProgress
import com.rafaelsoh.dime.domain.TimeFrame
import com.rafaelsoh.dime.domain.amountText
import com.rafaelsoh.dime.domain.anchored
import com.rafaelsoh.dime.domain.budgetFigures
import com.rafaelsoh.dime.domain.budgetSegments
import com.rafaelsoh.dime.domain.currency.ConversionReport
import com.rafaelsoh.dime.domain.currency.CurrencyConverter
import com.rafaelsoh.dime.domain.displayTitle
import com.rafaelsoh.dime.domain.icon
import com.rafaelsoh.dime.domain.isTransfer
import com.rafaelsoh.dime.domain.logSummary
import com.rafaelsoh.dime.domain.oneLegPerTransfer
import com.rafaelsoh.dime.domain.savingsProgress
import com.rafaelsoh.dime.domain.showsAverage
import com.rafaelsoh.dime.domain.span
import com.rafaelsoh.dime.domain.text
import com.rafaelsoh.dime.domain.title
import com.rafaelsoh.dime.domain.transferRoutes
import com.rafaelsoh.dime.domain.withoutGoalSpending
import com.rafaelsoh.dime.t
import com.rafaelsoh.dime.ui.account.accountIconDrawable
import com.rafaelsoh.dime.ui.components.UNCATEGORISED_COLOUR
import com.rafaelsoh.dime.ui.theme.DarkDimeColors
import com.rafaelsoh.dime.ui.theme.LightDimeColors
import com.rafaelsoh.dime.ui.theme.hexColor
import java.math.BigDecimal
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.roundToInt
import kotlin.math.sqrt

/**
 * The home and lock screen widgets, laid out like iOS's (app/ExpenditureWidget). Each is drawn to its exact size, since
 * Android neither loads an app's fonts in widgets nor lets their layouts measure, with places to tap laid over it.
 */
internal class WidgetRenderer(
    private val context: Context,
    private val rows: Snapshot,
    private val settings: SettingValues,
    private val converter: CurrencyConverter,
    private val now: Instant = Instant.now(),
    private val zone: ZoneId = ZoneId.systemDefault(),
) {
    constructor(app: DimeApplication, rows: Snapshot, settings: SettingValues) :
        this(app, rows, settings, CurrencyConverter(settings[Keys.currency], app.exchangeRates))

    private val fonts = WidgetFonts(context)
    private val density = context.resources.displayMetrics.density
    private val locale = Locale.getDefault()
    private val cents = settings[Keys.showCents]
    private val budgetMoney = BudgetMoney(converter.mainCurrency, cents)
    private val totalMoney = InsightsFormatter(converter.mainCurrency, cents)
    private val periods = PeriodSettings(settings[Keys.firstWeekday], settings[Keys.firstDayOfMonth])
    private val categories = rows.categories.associateBy { it.id }
    private val today = now.atZone(zone).toLocalDate()

    private class Target(val start: Float, val top: Float, val width: Float, val height: Float, val action: PendingIntent, val name: String)

    /** A drawing being made, and where it can be tapped. */
    private class Sheet(val pen: WidgetPen, var open: PendingIntent) {
        val targets = mutableListOf<Target>()
        val padding = if (pen.height < 70 || pen.width < 80) 8f else if (pen.height < 120) 12f else if (pen.width < 150) 14f else 16f
        val width = pen.width - padding * 2
        val bottom = pen.height - padding
    }

    /** The widget at every size its launcher shows it in, such as upright and sideways, from its [options]. */
    fun render(type: WidgetType, config: WidgetOptions, options: Bundle): RemoteViews {
        val sizes = if (Build.VERSION.SDK_INT >= 31) {
            BundleCompat.getParcelableArrayList(options, AppWidgetManager.OPTION_APPWIDGET_SIZES, SizeF::class.java)
                ?.filter { it.width > 0 && it.height > 0 }?.distinct()?.take(MAX_SIZES).orEmpty()
        } else emptyList()
        if (Build.VERSION.SDK_INT >= 31 && sizes.isNotEmpty()) {
            val scale = scale(sizes)
            return RemoteViews(sizes.associateWith { render(type, config, it, scale) })
        }

        // Upright, a launcher's cells are narrow and tall; sideways, wide and short.
        fun option(key: String) = options.getInt(key, 0).toFloat()
        val upright = SizeF(option(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH), option(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT))
        val sideways = SizeF(option(AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH), option(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT))
        val known = listOf(sideways, upright).filter { it.width > 0 && it.height > 0 }.distinct()
        if (known.size == 2) {
            val scale = scale(known)
            return RemoteViews(render(type, config, sideways, scale), render(type, config, upright, scale))
        }
        // Not placed yet: a typical phone's cells.
        val size = known.firstOrNull() ?: SizeF(type.columns * 73f - 16, type.rows * 118f - 16)
        return render(type, config, size, scale(listOf(size)))
    }

    /** Pixels per dp. Android refuses a widget whose pictures come to more than one and a half screens. */
    private fun scale(sizes: List<SizeF>): Float {
        val screen = context.resources.displayMetrics.run { widthPixels.toFloat() * heightPixels }
        val drawn = sizes.sumOf { (it.width * it.height).toDouble() }.toFloat() * density * density * (if (followsPhone) 2 else 1)
        return if (drawn > screen) density * sqrt(screen / drawn) else density
    }

    /** Whether light and dark are both drawn, for the launcher to pick as the phone switches. */
    private val followsPhone = settings[Keys.colourScheme] == 0 && Build.VERSION.SDK_INT >= 31

    private fun render(type: WidgetType, config: WidgetOptions, size: SizeF, scale: Float): RemoteViews {
        val dark = when (settings[Keys.colourScheme]) {
            1 -> false
            2 -> true
            else -> context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES
        }
        val sheet = draw(type, config, size, scale, dark && !followsPhone)
        return RemoteViews(context.packageName, R.layout.dime_widget).apply {
            if (Build.VERSION.SDK_INT >= 31 && followsPhone) {
                show(sheet, draw(type, config, size, scale, dark = true))
            } else {
                setInt(android.R.id.background, "setBackgroundResource", if (dark) R.drawable.widget_background_dark else R.drawable.widget_background_light)
                setImageViewBitmap(R.id.widget_content, sheet.pen.bitmap)
            }
            setContentDescription(R.id.widget_content, sheet.pen.description)
            setOnClickPendingIntent(android.R.id.background, sheet.open)
            removeAllViews(R.id.widget_targets)
            sheet.targets.forEach { addView(R.id.widget_targets, place(it, sheet.pen)) }
        }
    }

    @RequiresApi(31)
    private fun RemoteViews.show(light: Sheet, dark: Sheet) =
        setIcon(R.id.widget_content, "setImageIcon", Icon.createWithBitmap(light.pen.bitmap), Icon.createWithBitmap(dark.pen.bitmap))

    private fun place(target: Target, pen: WidgetPen) = RemoteViews(context.packageName, R.layout.dime_widget_target).apply {
        val (left, right) = pen.across(target.start, target.width)
        fun px(dp: Float) = (dp * density).roundToInt().coerceAtLeast(0)
        setViewPadding(R.id.widget_target_place, px(left), px(target.top), px(pen.width - right), px(pen.height - target.top - target.height))
        setOnClickPendingIntent(R.id.widget_target, target.action)
        setContentDescription(R.id.widget_target, target.name)
    }

    private fun draw(type: WidgetType, config: WidgetOptions, size: SizeF, scale: Float, dark: Boolean): Sheet {
        val pen = WidgetPen(context, fonts, size.width, size.height, scale, if (dark) DarkDimeColors else LightDimeColors)
        return Sheet(pen, launchDime(context, "log")).apply {
            when (type) {
                WidgetType.Recent -> recent(config)
                WidgetType.Insights -> insights(config)
                WidgetType.Budget, WidgetType.LockBudget -> budget(config.selected)
                WidgetType.Overall -> overall()
                WidgetType.Expense -> newExpense()
                WidgetType.QuickAdd -> quickAdds()
                WidgetType.Savings -> savings(config.selected)
            }
        }
    }

    // Recent transactions

    private fun Sheet.recent(config: WidgetOptions) {
        val frame = LogTimeFrame.fromRaw(config.frame)
        val totals = logSummary(rows.transactions, frame, now, zone, periods, converter)
        val total = when (config.total) { 2 -> totals.income; 3 -> totals.spent; else -> totals.net }
        val word = when (config.total) { 2 -> t("earned"); 3 -> t("spent"); else -> t("net") }
        // Only net totals carry a sign, like the Net figure in Insights.
        val sign = if (config.total == 2 || config.total == 3) "" else when (total.value.signum()) { 1 -> "+"; -1 -> "−"; else -> "" }
        val title = "$word ${periodWords(frame)}".replaceFirstChar { it.titlecase(locale) }
        val amount = amount(totalMoney.layout, totalMoney.number(total.value.abs()), total.report.approximate + sign)

        var y = heading(title, amount, large = pen.height >= 300) ?: return
        val start = frame.period?.let { Periods.containing(today, it, periods).start.atStartOfDay(zone).toInstant() }
        val recent = rows.transactions.filter { it.date <= now && (start == null || it.date >= start) }
            .sortedByDescending { it.date }.oneLegPerTransfer()
        val roomy = pen.height >= 300
        val end = if (roomy) bottom - LOG_BUTTON - 10 else bottom
        if (roomy) logButton(padding, bottom - LOG_BUTTON, width)
        if (recent.isEmpty()) {
            val line = pen.lineHeight(14f)
            if (end - y >= line) centred(t("No recent expenses"), y + (end - y - line) / 2)
            return
        }

        y += if (roomy) 10 else 8
        if (roomy) {
            pen.text(t("Recent expenses"), padding, y, width, 14f, WidgetWeight.SemiBold, pen.colors.subtitleText)
            y += pen.lineHeight(14f) + 8
        }
        // Too narrow for both side by side: the amount goes under the name.
        val narrow = width < 150
        var tile = if (roomy) 26f else if (narrow) 30f else 22f
        val gap = 7f
        val count = ((end - y + gap) / (tile + gap)).toInt()
        if (!narrow && count > 0) tile = ((end - y + gap) / count - gap).coerceIn(tile, 27f)
        // Spread to the bottom when there are enough to reach it.
        val step = tile + if (count > 1 && recent.size >= count) (end - y - count * tile) / (count - 1) else gap
        val routes = transferRoutes(rows.transactions)
        val names = rows.accounts.associate { it.id to it.name }
        recent.take(count).forEach { transaction ->
            val route = transaction.transferId?.let { routes[it]?.title(names) }
            row(transaction, transaction.displayTitle(route), y, tile, if (roomy) 15f else 13f, narrow)
            y += step
        }
    }

    private fun Sheet.row(transaction: Transaction, name: String, y: Float, tile: Float, size: Float, narrow: Boolean) {
        val amount = transaction.amountText(cents, settings[Keys.showExpenseOrIncomeSign], transaction.isTransfer)
        tile(categories[transaction.categoryId], transaction.income, padding, y, tile, transaction.isTransfer)
        val top = y + (tile - pen.lineHeight(size)) / 2
        val room = width - tile - 8
        targets += Target(padding - 4, y - 2, width + 8, tile + 4, launchDime(context, "log", "id", transaction.id), "$name, $amount")
        val color = if (transaction.income && !transaction.isTransfer) pen.colors.incomeGreen else if (narrow) pen.colors.subtitleText else pen.colors.primaryText
        if (narrow) {
            val first = y + (tile - pen.lineHeight(13f) - pen.lineHeight(12f)) / 2
            pen.text(name, padding + tile + 8, first, room, 13f, WidgetWeight.Medium, pen.colors.primaryText)
            pen.text(amount, padding + tile + 8, first + pen.lineHeight(13f), room, 12f, WidgetWeight.Medium, color, minScale = 0.7f)
            return
        }
        val taken = minOf(pen.textWidth(amount, size, WidgetWeight.Medium) + 1, room * 0.6f)
        pen.text(name, padding + tile + 8, top, room - taken - 8, size, WidgetWeight.Medium, pen.colors.primaryText)
        pen.text(amount, padding + tile + 8 + room - taken, top, taken, size, WidgetWeight.Medium, color, minScale = 0.7f, atEnd = true)
    }

    private fun periodWords(frame: LogTimeFrame) = when (frame) {
        LogTimeFrame.Today -> t("today")
        LogTimeFrame.Week -> t("this week")
        // The user's month, named after the calendar month most of it falls in.
        LogTimeFrame.Month -> t("in %@", DateTimeFormatter.ofPattern("LLL", locale).format(Periods.containing(today, TimeFrame.Month, periods).start.plusDays(14)))
        LogTimeFrame.Year -> t("in %@", DateTimeFormatter.ofPattern("yyyy", locale).format(today))
        LogTimeFrame.AllTime -> t("all time")
    }

    // Insights

    private fun Sheet.insights(config: WidgetOptions) {
        open = launchDime(context, "insights")
        val income = config.total == 2
        val frame = when (LogTimeFrame.fromRaw(config.frame)) {
            LogTimeFrame.Month -> InsightsTimeFrame.Month
            LogTimeFrame.Year -> InsightsTimeFrame.Year
            else -> InsightsTimeFrame.Week
        }
        val title = when (frame) {
            InsightsTimeFrame.Month -> if (income) t("Earned this month") else t("Spent this month")
            InsightsTimeFrame.Year -> if (income) t("Earned this year") else t("Spent this year")
            else -> if (income) t("Earned this week") else t("Spent this week")
        }
        val insights = Insights(rows.transactions, converter, now, zone, periods)
        val period = insights.currentPeriod(frame)
        val dashboard = insights.dashboard(period, incomeTracking = income)
        val figures = dashboard.income?.takeIf { income } ?: dashboard.spent
        val amount = amount(totalMoney.layout, totalMoney.number(figures.total.value), figures.total.report.approximate)
        val color = if (income) pen.colors.incomeGreen else pen.colors.primaryText

        // Wide and short, it's iOS's medium widget; otherwise its two halves are stacked.
        val beside = pen.width >= 260 && pen.width > pen.height * 1.6f
        val split = if (beside) width * 0.42f else 0f
        val chartWidth = if (beside) width - split - 16 else width
        val y = (heading(title, amount, large = !beside && pen.height >= 300, width = chartWidth, button = !beside) ?: return) + 8
        if (beside) {
            chart(figures.bars, figures.average, color, padding, y, chartWidth, bottom - y)
            categories(figures.categories, income, padding + chartWidth + 16, padding, split, bottom - padding, button = true)
            return
        }
        val room = bottom - y
        val rows = when { room < 118 -> 0; room < 190 -> 2; room < 250 -> 3; else -> 4 }.coerceAtMost(figures.categories.size)
        val below = if (rows == 0) 0f else SHARE_BAR + 10 + rows * (CATEGORY_ROW + 5) - 5
        chart(figures.bars, figures.average, color, padding, y, width, if (rows == 0) room else room - below - 12)
        if (rows > 0) categories(figures.categories, income, padding, bottom - below, width, below, button = false)
    }

    private fun Sheet.chart(bars: List<InsightsBucket>, average: BigDecimal, color: Color, start: Float, top: Float, width: Float, height: Float) {
        if (height < 14 || bars.isEmpty()) return
        val labels = if (height >= 40) pen.lineHeight(11f) + 2 else 0f
        val tall = height - labels
        val spacing = if (bars.size > 20) 1.5f else if (bars.size > 8) 3f else 6f
        val radius = if (bars.size > 20) 1.5f else if (bars.size > 8) 3f else 5f
        val track = if (bars.size > 20) 0.055f else 0.07f
        val bar = (width - spacing * (bars.size - 1)) / bars.size
        val most = maxOf(bars.maxOf { it.value.toFloat() }, average.toFloat()).let { if (it > 0) it * 1.1f else 1f }
        bars.forEachIndexed { index, bucket ->
            val x = start + index * (bar + spacing)
            pen.box(x, top, bar, tall, radius, pen.colors.primaryText.copy(alpha = if (bucket.isFuture) track / 2 else track))
            if (bucket.value.signum() > 0) {
                val filled = maxOf(3f, tall * bucket.value.toFloat() / most)
                pen.box(x, top + tall - filled, bar, filled, radius, if (bucket.isCurrent) color else color.copy(alpha = 0.7f))
            }
            if (labels > 0 && bucket.label.isNotEmpty()) {
                val size = pen.textWidth(bucket.label, 11f, WidgetWeight.Medium)
                val at = (x + (bar - size) / 2).coerceIn(start, maxOf(start, start + width - size))
                val shade = if (bucket.isCurrent) pen.colors.primaryText else pen.colors.subtitleText
                pen.text(bucket.label, at, top + tall + 2, size + 2, 11f, WidgetWeight.Medium, shade, spoken = false)
            }
        }
        if (!showsAverage(bars, average)) return
        val y = top + tall - tall * average.toFloat() / most
        pen.dashedLine(start, y, width, pen.colors.subtitleText)
        if (tall < 40) return
        // Just above the line, or below it when that's too close to the top.
        val words = t("avg ") + totalMoney.compact(average)
        val high = pen.lineHeight(11f) + 1
        val wide = pen.textWidth(words, 11f, WidgetWeight.SemiBold) + 10
        val at = if (y - 2 - high >= top) y - 2 - high else minOf(y + 2, top + tall - high)
        pen.box(start + width - wide, at, wide, high, high / 2, pen.colors.primaryBackground.copy(alpha = 0.9f))
        pen.text(words, start + width - wide + 5, at + 0.5f, wide - 5, 11f, WidgetWeight.SemiBold, pen.colors.subtitleText)
    }

    /** The share bar and top categories from Insights' Categories card, as many as fit above the button. */
    private fun Sheet.categories(all: List<CategoryTotal>, income: Boolean, start: Float, top: Float, width: Float, height: Float, button: Boolean) {
        val showsButton = button && height >= SHARE_BAR + 10 + CATEGORY_ROW + 10 + LOG_BUTTON
        if (showsButton) logButton(start, top + height - LOG_BUTTON, width)
        val room = if (showsButton) height - LOG_BUTTON - 10 else height
        if (all.isEmpty()) {
            pen.text(t("No transactions"), start, top + (room - pen.lineHeight(13f)) / 2, width, 13f, WidgetWeight.Medium, pen.colors.subtitleText, minScale = 0.8f)
            return
        }
        fun colour(index: Int): Color {
            val category = categories[all[index].slice.categoryId]
            return hexColor(if (category == null) UNCATEGORISED_COLOUR else if (income) CategoryColours[index % CategoryColours.size] else category.colour)
        }
        val shown = all.indices.filter { all[it].share >= 0.01 }
        val sum = shown.sumOf { all[it].share }.coerceAtLeast(0.0001)
        pen.meter(start, top, width, SHARE_BAR, shown.map { all[it].share / sum to colour(it) })
        var y = top + SHARE_BAR + 10
        val count = ((room - SHARE_BAR - 10 + 5) / (CATEGORY_ROW + 5)).toInt()
        all.take(count).forEachIndexed { index, total ->
            val category = categories[total.slice.categoryId]
            tile(category, income, start, y, CATEGORY_ROW, color = colour(index))
            val line = y + (CATEGORY_ROW - pen.lineHeight(13f)) / 2
            val percent = "${total.percent}%"
            val taken = pen.textWidth(percent, 13f, WidgetWeight.Medium) + 1
            pen.text(category?.name ?: t("Uncategorised"), start + CATEGORY_ROW + 6, line, width - CATEGORY_ROW - 12 - taken, 13f, WidgetWeight.Medium, pen.colors.primaryText, minScale = 0.9f)
            pen.text(percent, start + width - taken, line, taken, 13f, WidgetWeight.Medium, pen.colors.subtitleText, atEnd = true)
            y += CATEGORY_ROW + 5
        }
    }

    // Budgets

    private fun Sheet.overall() {
        val budget = rows.budgets.find { it.isOverall }
        if (budget != null) return budget(budget, null)
        open = launchDime(context, "budget")
        pen.message(t("Create your overall budget in the app"), padding)
    }

    /** The budget with this id; until one is chosen, the overall one or else the first. */
    private fun Sheet.budget(selected: String) {
        open = launchDime(context, "budget")
        val budget = if (selected.isNotEmpty()) rows.budgets.find { it.id == selected }
            else rows.budgets.firstOrNull { it.isOverall } ?: rows.budgets.firstOrNull { it.categoryId in categories }
        val category = budget?.categoryId?.let { categories[it] }
        when {
            budget != null && (budget.isOverall || category != null) -> budget(budget, category)
            selected.isNotEmpty() -> pen.message(t("Budget no longer exists - please select new budget from widget options."), padding, 13f)
            else -> pen.message(t("No budgets yet"), padding)
        }
    }

    private fun Sheet.budget(saved: Budget, category: Category?) {
        open = launchDime(context, "budget", "id", saved.id)
        val budget = saved.anchored(periods, zone)
        val counted = rows.transactions.withoutGoalSpending(rows.accounts)
        val figures = budgetFigures(budget, counted, budget.span(now, zone), rows.accounts.mapTo(HashSet()) { it.id }, converter)
        val snapshot = figures.snapshot
        val budgeted = rows.budgets.mapNotNull { categories[it.categoryId] }.associateBy { it.id }
        val segments = if (category != null) listOf(BudgetSegment("fill", snapshot.share, category.colour))
            else budgetSegments(figures.transactions, budgeted, snapshot.amount.max(snapshot.spent), converter)
        val limit = budgetMoney.whole(snapshot.amount)
        tile(
            name = category?.name ?: t("Overall"),
            tint = category?.let { hexColor(it.colour) } ?: pen.colors.primaryText,
            emoji = category?.emoji,
            symbol = if (category == null) R.drawable.ic_account_chart_pie else null,
            showsSymbol = false,
            amount = amount(budgetMoney.layout, budgetMoney.number(snapshot.difference), figures.spending.report.approximate),
            word = if (snapshot.isOver) t("over %@", limit) else t("left of %@", limit),
            status = snapshot.widgetStatus,
            parts = segments.map { it.share to (it.colour?.let { colour -> hexColor(colour) } ?: pen.colors.primaryText.copy(alpha = 0.42f)) },
            tick = snapshot.span.elapsed.takeIf { snapshot.showsTick },
            badge = if (snapshot.isOver) R.drawable.ic_sf_exclamationmark_circle_fill to null else null,
        )
    }

    /** iOS's widgets leave out how long is left, so a budget that's on track has none. */
    private val BudgetSnapshot.widgetStatus
        get() = when (status) {
            BudgetStatus.OnTrack, BudgetStatus.AbovePace -> null
            BudgetStatus.NearLimit -> t("Close to limit")
            BudgetStatus.Over -> t("Resets %@", span.resetText())
            BudgetStatus.Ended -> span.name()
            BudgetStatus.Fresh -> t("Nothing spent yet")
        }

    // Goals and debts

    /** The chosen goal or debt; until one is chosen, the first still going, goals before debts. */
    private fun Sheet.savings(selected: String) {
        open = launchDime(context, "goals")
        val plans = rows.accounts.filter { it.kind != AccountKind.Everyday }.sortedWith(compareBy({ it.kind == AccountKind.Debt }, { it.sortOrder }))
        fun progress(id: String) = plans.find { it.id == id }?.let { savingsProgress(it, rows.transactions, converter, now, zone) }
        val shown: SavingsProgress? = if (selected.isNotEmpty()) progress(selected)
            else plans.asSequence().mapNotNull { progress(it.id) }.let { all -> all.firstOrNull { !it.done } ?: all.firstOrNull() }
        if (shown == null) {
            pen.message(t("No goals or debts"), padding)
            return
        }
        val account = shown.account
        val debt = account.kind == AccountKind.Debt
        open = launchDime(context, if (debt) "debts" else "goals", "id", account.id)
        val money = BudgetMoney(shown.currency, cents)
        tile(
            name = account.name,
            tint = if (debt) pen.colors.primaryText else pen.colors.incomeGreen,
            symbol = accountIconDrawable(account.icon),
            amount = amount(money.layout, money.number(shown.amount.max(BigDecimal.ZERO)), shown.balance.report.approximate),
            word = shown.text(cents, now, zone).status,
            parts = listOf(shown.share.toDouble() to if (debt) pen.colors.primaryText else pen.colors.incomeGreen),
            badge = if (shown.done) R.drawable.ic_sf_checkmark_circle_fill to pen.colors.incomeGreen else null,
        )
    }

    /** iOS's small budget tile, which goals and debts share: a name, an amount over what it's of, and a bar. */
    private fun Sheet.tile(
        name: String, tint: Color, amount: CharSequence, word: String, parts: List<Pair<Double, Color>>,
        emoji: String? = null, @DrawableRes symbol: Int? = null, showsSymbol: Boolean = true, status: String? = null, tick: Double? = null, badge: Pair<Int, Color?>? = null,
    ) {
        val colors = pen.colors
        if (pen.height < 80) {
            // One short row, as on iOS's lock screen: the name, the amount and what it's of, and the bar.
            val gap = 3f
            // Clear of the widget's round corners.
            val padding = minOf(16f, pen.width * 0.12f)
            val width = pen.width - padding * 2
            val high = pen.lineHeight(13f) + pen.lineHeight(14f) + gap + 6
            var y = (pen.height - high) / 2
            pen.text(listOfNotNull(emoji, name).joinToString(" "), padding, y, width, 13f, WidgetWeight.SemiBold, colors.subtitleText)
            y += pen.lineHeight(13f)
            val line = SpannableStringBuilder(amount).append(" ").append(word, ForegroundColorSpan(colors.subtitleText.toArgb()), Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
            pen.text(line, padding, y, width, 14f, WidgetWeight.SemiBold, colors.primaryText, minScale = 0.8f)
            pen.meter(padding, y + pen.lineHeight(14f) + gap, width, 6f, parts)
            return
        }

        // An iOS tile is square; upright cells are taller, so there the emoji or symbol gets a tile of its own.
        val tall = pen.height >= 170 && pen.height > pen.width * 1.3f
        val end = padding + width - if (badge != null) 22 else 0
        var top = padding + pen.lineHeight(15f)
        if (tall) {
            pen.tile(emoji.orEmpty(), if (emoji == null) symbol else null, tint, padding, padding, 40f)
            if (badge != null) pen.icon(badge.first, padding + width - 20, padding, 20f, badge.second)
            pen.text(name, padding, padding + 48, width, 15f, WidgetWeight.SemiBold, colors.primaryText, minScale = 0.8f)
            top += 48
        } else {
            var x = padding
            if (emoji != null) x += pen.text(emoji, x, padding, width, 15f, WidgetWeight.Medium, colors.primaryText, spoken = false) + 5
            if (symbol != null && showsSymbol) {
                pen.icon(symbol, x, padding + (pen.lineHeight(15f) - 17) / 2, 17f, colors.subtitleText)
                x += 22
            }
            pen.text(name, x, padding, end - x, 15f, WidgetWeight.SemiBold, colors.primaryText, minScale = 0.85f)
            if (badge != null) pen.icon(badge.first, padding + width - 18, padding + (pen.lineHeight(15f) - 18) / 2, 18f, badge.second)
        }

        // Up from the bottom, as far as there's room.
        val thick = if (pen.height < 120) 8f else 10f
        var y = bottom - thick
        pen.meter(padding, y, width, thick, parts, tick)
        y -= if (pen.height < 120) 7 else 11
        val big = if (pen.height < 120) 20f else 28f
        val fits = status != null && y - top >= pen.lineHeight(big) + pen.lineHeight(14f) + pen.lineHeight(12f)
        if (fits) y -= pen.lineHeight(12f)
        val statusTop = y
        y -= pen.lineHeight(14f)
        val wordTop = y
        // Drawn from the top down, the order a screen reader should say them in.
        pen.text(amount, padding, y - pen.lineHeight(big), width, big, WidgetWeight.SemiBold, colors.primaryText, minScale = 0.5f)
        pen.text(word, padding, wordTop, width, 14f, WidgetWeight.Medium, colors.subtitleText, minScale = 0.8f)
        if (fits) pen.text(status!!, padding, statusTop, width, 12f, WidgetWeight.Medium, colors.subtitleText, minScale = 0.8f)
    }

    // New expense

    private fun Sheet.newExpense() {
        open = launchDime(context, "newExpense")
        val name = t("New Expense")
        val line = pen.lineHeight(16f)
        val stacked = pen.width >= 100 && pen.height >= 90
        val beside = !stacked && pen.width - pen.height - padding >= pen.textWidth(name, 13f, WidgetWeight.SemiBold)
        val size = if (stacked) minOf(52f, bottom - padding - line - 6) else minOf(52f, pen.width - padding * 2, pen.height - padding * 2)
        val x = if (stacked || beside) padding else (pen.width - size) / 2
        val y = if (stacked) padding else (pen.height - size) / 2
        pen.box(x, y, size, size, size / 2, pen.colors.darkBackground)
        pen.icon(R.drawable.ic_sf_plus, x + size * 0.29f, y + size * 0.29f, size * 0.42f, pen.colors.lightIcon)
        when {
            stacked -> pen.text(name, padding, bottom - line, width, 16f, WidgetWeight.SemiBold, pen.colors.primaryText, minScale = 0.75f)
            beside -> pen.text(name, x + size + 10, (pen.height - line) / 2, width - size - 10, 16f, WidgetWeight.SemiBold, pen.colors.primaryText, minScale = 0.8f)
            else -> pen.say(name)
        }
    }

    // Quick Add

    private fun Sheet.quickAdds() {
        open = launchDime(context, "quickAdd")
        val templates = rows.quickAdds.sortedBy { it.sortOrder }.take(QuickAdd.LIMIT)
        if (templates.isEmpty()) {
            pen.message(t("Add templates in Settings to log them from here."), padding)
            return
        }
        val gap = 8f
        val inset = minOf(padding, 14f)
        val across = pen.width - inset * 2
        val down = pen.height - inset * 2
        val lines = if (down >= 40 * 2 + gap) 2 else 1
        val columns = if (lines == 2) 2 else if (across >= 400) QuickAdd.LIMIT else 2
        val wide = (across - gap * (columns - 1)) / columns
        val high = (down - gap * (lines - 1)) / lines
        repeat(lines * columns) { index ->
            val x = inset + index % columns * (wide + gap)
            val y = inset + index / columns * (high + gap)
            val template = templates.getOrNull(index)
            if (template != null) quickAdd(template, x, y, wide, high) else {
                pen.dashedBox(x, y, wide, high, 16f, pen.colors.subtitleText.copy(alpha = 0.3f))
                pen.icon(R.drawable.ic_sf_plus, x + (wide - 14) / 2, y + (high - 14) / 2, 14f, pen.colors.subtitleText)
                targets += Target(x, y, wide, high, launchDime(context, "quickAdd"), t("Add a template"))
            }
        }
    }

    private fun Sheet.quickAdd(template: QuickAdd, x: Float, y: Float, wide: Float, high: Float) {
        val category = categories[template.categoryId]
        val name = template.note.ifBlank { category?.name ?: if (template.income) t("Income") else t("Expense") }
        val amount = (if (template.income) "+" else "") + Money.format(template.amount, template.currency, cents)
        val colors = pen.colors
        pen.box(x, y, wide, high, 16f, hexColor(category?.colour ?: UNCATEGORISED_COLOUR).copy(alpha = 0.18f))
        val stacked = high >= 84
        val tight = !stacked && wide < 110
        val icon = if (stacked) 28f else if (tight) 22f else 26f
        val inset = if (tight) 8f else 10f
        val nameSize = if (stacked) 15f else 13f
        val amountSize = if (stacked) 14f else 13f
        val text = pen.lineHeight(nameSize) + pen.lineHeight(amountSize)
        tile(category, template.income, x + inset, if (stacked) y + inset else y + (high - icon) / 2, icon, background = false)
        val start = if (stacked) x + inset else x + inset + icon + if (tight) 5 else 7
        val top = if (stacked) y + high - inset - text else y + (high - text) / 2
        val room = x + wide - inset - start
        pen.text(name, start, top, room, nameSize, WidgetWeight.SemiBold, colors.primaryText, minScale = 0.9f)
        pen.text(amount, start, top + pen.lineHeight(nameSize), room, amountSize, WidgetWeight.Medium, if (template.income) colors.incomeGreen else colors.subtitleText, minScale = 0.7f)
        targets += Target(x, y, wide, high, quickAddAction(context, template.id), t("Log %@, %@", name, amount))
    }

    // Shared pieces

    /**
     * A card's title over its amount, with a round button to log an expense beside them. Returns where they end, or null
     * when the widget is too short for more, and they were all it shows.
     */
    private fun Sheet.heading(title: String, amount: CharSequence, large: Boolean, width: Float = this.width, button: Boolean = !large): Float? {
        val small = pen.height < 80
        val big = if (large) 32f else if (small) 20f else 22f
        val high = pen.lineHeight(15f) + pen.lineHeight(big)
        val top = if (small) (pen.height - high) / 2 else padding
        val round = 32f
        val showsButton = button && width >= 110 && !large
        val room = if (showsButton) width - round - 8 else width
        pen.text(title, padding, top, room, 15f, WidgetWeight.SemiBold, pen.colors.subtitleText, minScale = 0.8f)
        pen.text(amount, padding, top + pen.lineHeight(15f), room, big, WidgetWeight.SemiBold, pen.colors.primaryText, minScale = 0.6f)
        if (showsButton) {
            val x = padding + width - round
            val y = if (small) (pen.height - round) / 2 else top + 2
            pen.box(x, y, round, round, round / 2, pen.colors.darkBackground)
            pen.icon(R.drawable.ic_sf_plus, x + 9, y + 9, 14f, pen.colors.lightIcon)
            targets += Target(x - 8, y - 8, round + 16, round + 16, launchDime(context, "newExpense"), t("New Expense"))
        }
        return (top + high).takeUnless { small }
    }

    /** iOS `WidgetNewExpenseButton`: the dark capsule with a plus. */
    private fun Sheet.logButton(start: Float, top: Float, width: Float) {
        val name = t("widget-log-button")
        val icon = 13f
        pen.box(start, top, width, LOG_BUTTON, LOG_BUTTON / 2, pen.colors.darkBackground)
        val text = minOf(pen.textWidth(name, 15f, WidgetWeight.SemiBold) + 1, width - icon - 26)
        val x = start + (width - icon - 6 - text) / 2
        pen.icon(R.drawable.ic_sf_plus, x, top + (LOG_BUTTON - icon) / 2, icon, pen.colors.lightIcon)
        pen.text(name, x + icon + 6, top + (LOG_BUTTON - pen.lineHeight(15f)) / 2, text, 15f, WidgetWeight.SemiBold, pen.colors.lightIcon, minScale = 0.8f, spoken = false)
        targets += Target(start, top, width, LOG_BUTTON, launchDime(context, "newExpense"), t("New Expense"))
    }

    private fun Sheet.centred(text: String, y: Float) {
        val taken = minOf(pen.textWidth(text, 14f, WidgetWeight.Medium) + 1, width)
        pen.text(text, padding + (width - taken) / 2, y, taken, 14f, WidgetWeight.Medium, pen.colors.subtitleText, minScale = 0.8f)
    }

    private fun Sheet.tile(
        category: Category?, income: Boolean, start: Float, top: Float, size: Float, transfer: Boolean = false, background: Boolean = true,
        color: Color = hexColor(category?.colour?.takeUnless { transfer } ?: UNCATEGORISED_COLOUR),
    ) {
        val symbol = when {
            transfer -> R.drawable.ic_sf_arrow_left_arrow_right
            category != null -> null
            income -> R.drawable.ic_sf_arrow_down_left
            else -> R.drawable.ic_sf_arrow_up_right
        }
        pen.tile(category?.emoji.orEmpty(), symbol, color, start, top, size, background)
    }

    /** [number] with its currency's symbol in grey, as on iOS. */
    private fun Sheet.amount(layout: CurrencyLayout, number: String, sign: String): CharSequence {
        val grey = pen.colors.subtitleText.toArgb()
        return SpannableStringBuilder()
            .append(sign + layout.prefix, ForegroundColorSpan(grey), Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
            .append(number)
            .append(layout.suffix, ForegroundColorSpan(grey), Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
    }

    private val ConversionReport.approximate get() = if (isApproximate || !isComplete) "≈ " else ""

    private companion object {
        const val LOG_BUTTON = 32f
        const val SHARE_BAR = 10f
        const val CATEGORY_ROW = 20f
        /** What RemoteViews takes. */
        const val MAX_SIZES = 16
    }
}

internal fun frameLabel(frame: LogTimeFrame): String = when (frame) {
    LogTimeFrame.Today -> "Today"
    LogTimeFrame.Week -> "This Week"
    LogTimeFrame.Month -> "This Month"
    LogTimeFrame.Year -> "This Year"
    LogTimeFrame.AllTime -> "All Time"
}
