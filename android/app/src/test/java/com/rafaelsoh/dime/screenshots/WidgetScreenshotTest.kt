package com.rafaelsoh.dime.screenshots

import android.app.Application
import android.appwidget.AppWidgetManager
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.os.Bundle
import android.util.SizeF
import android.view.View
import android.widget.FrameLayout
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.preferencesOf
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.rafaelsoh.dime.Strings
import com.rafaelsoh.dime.data.db.QuickAdd
import com.rafaelsoh.dime.data.db.Snapshot
import com.rafaelsoh.dime.data.prefs.Keys
import com.rafaelsoh.dime.data.prefs.SettingValues
import com.rafaelsoh.dime.domain.LogTimeFrame
import com.rafaelsoh.dime.domain.currency.CurrencyConverter
import com.rafaelsoh.dime.integration.WidgetOptions
import com.rafaelsoh.dime.integration.WidgetRenderer
import com.rafaelsoh.dime.integration.WidgetType
import org.junit.After
import org.junit.Before
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import java.io.File
import java.math.BigDecimal
import java.util.Locale

/**
 * Every widget as a launcher shows it, at the sizes a Pixel gives them. The widget picker's pictures in res/drawable-xxhdpi and
 * res/drawable-night-xxhdpi are the ones this writes to build/screenshots/widget-previews.
 */
@RunWith(AndroidJUnit4::class)
@Config(sdk = [36], application = Application::class, qualifiers = "w411dp-h914dp-xxhdpi")
class WidgetScreenshotTest {
    private val app = ApplicationProvider.getApplicationContext<Context>()

    // A launcher is another app, so it inflates widgets against a restricted context, which loads no fonts of ours.
    private val launcher get() = app.createPackageContext(app.packageName, Context.CONTEXT_RESTRICTED)

    @Before fun strings() = Strings.load(app.assets, app.resources.configuration.locales[0])

    @After fun english() = Strings.load(app.assets, Locale.ENGLISH)

    private fun quickAdd(name: String, amount: String, category: String, order: Int, income: Boolean = false) =
        QuickAdd(amount = BigDecimal(amount), currency = "USD", income = income, note = name, categoryId = category, sortOrder = order)

    private val rows = Snapshot(
        accounts = Samples.savingsAccounts, categories = Samples.categories, budgets = Samples.budgets,
        transactions = Samples.history + Samples.setAside,
        quickAdds = listOf(quickAdd("Coffee", "4.5", Samples.food.id, 0), quickAdd("Bus", "2.9", Samples.transport.id, 1), quickAdd("Netflix", "15.49", Samples.subscriptions.id, 2)),
    )

    private fun cells(columns: Int, rows: Int) = SizeF(columns * 73f - 16, rows * 118f - 16)
    private fun sideways(columns: Int, rows: Int) = SizeF(columns * 142f - 15, rows * 66f - 15)

    private fun renderer(rows: Snapshot, scheme: Int, vararg extra: Preferences.Pair<*>) = WidgetRenderer(
        app, rows, SettingValues(preferencesOf(Keys.colourScheme.key to scheme, Keys.currency.key to "USD", *extra)),
        CurrencyConverter("USD", null), Samples.NOW, Samples.ZONE,
    )

    private fun picture(renderer: WidgetRenderer, type: WidgetType, size: SizeF, options: WidgetOptions = WidgetOptions()): Bitmap {
        val bundle = Bundle().apply { putParcelableArrayList(AppWidgetManager.OPTION_APPWIDGET_SIZES, arrayListOf(size)) }
        val view = renderer.render(type, options, bundle).apply(launcher, FrameLayout(launcher))
        val density = app.resources.displayMetrics.density
        val width = (size.width * density).toInt()
        val height = (size.height * density).toInt()
        view.measure(View.MeasureSpec.makeMeasureSpec(width, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(height, View.MeasureSpec.EXACTLY))
        view.layout(0, 0, width, height)
        return Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888).also { view.draw(Canvas(it)) }
    }

    private fun save(bitmap: Bitmap, path: String, format: Bitmap.CompressFormat = Bitmap.CompressFormat.PNG) =
        File("build/screenshots/$path").apply { parentFile!!.mkdirs() }.outputStream().use { bitmap.compress(format, 100, it) }

    /** [pictures] in rows on a grey home screen. */
    private fun sheet(name: String, pictures: List<Bitmap>) {
        val gap = 36
        val across = 2400
        val places = mutableListOf<Pair<Int, Int>>()
        var x = gap
        var y = gap
        var tallest = 0
        for (picture in pictures) {
            if (x + picture.width + gap > across) { x = gap; y += tallest + gap; tallest = 0 }
            places += x to y
            x += picture.width + gap
            tallest = maxOf(tallest, picture.height)
        }
        val all = Bitmap.createBitmap(across, y + tallest + gap, Bitmap.Config.ARGB_8888)
        Canvas(all).apply {
            drawColor(Color.rgb(122, 138, 160))
            pictures.zip(places).forEach { (picture, place) -> drawBitmap(picture, place.first.toFloat(), place.second.toFloat(), null) }
        }
        save(all, "$name.png")
    }

    private val food = WidgetOptions(selected = "B-FOOD")
    private val placed = listOf(
        Triple(WidgetType.Recent, 3 to 2, WidgetOptions()), Triple(WidgetType.Insights, 4 to 2, WidgetOptions()), Triple(WidgetType.QuickAdd, 4 to 2, WidgetOptions()),
        Triple(WidgetType.Budget, 2 to 2, food), Triple(WidgetType.Overall, 2 to 2, WidgetOptions()),
        Triple(WidgetType.Savings, 2 to 2, WidgetOptions(Samples.trip.id)), Triple(WidgetType.Savings, 2 to 2, WidgetOptions(Samples.carLoan.id)),
        Triple(WidgetType.LockBudget, 2 to 1, food), Triple(WidgetType.Expense, 1 to 1, WidgetOptions()),
    )
    private val resized = listOf(
        Triple(WidgetType.Recent, 4 to 4, WidgetOptions(frame = LogTimeFrame.Month.raw, total = 3)), Triple(WidgetType.Insights, 4 to 3, WidgetOptions(frame = LogTimeFrame.Month.raw)),
        Triple(WidgetType.QuickAdd, 4 to 3, WidgetOptions()), Triple(WidgetType.Insights, 5 to 4, WidgetOptions(frame = LogTimeFrame.Year.raw, total = 2)),
        Triple(WidgetType.Insights, 5 to 1, WidgetOptions()), Triple(WidgetType.Recent, 4 to 1, WidgetOptions()),
        Triple(WidgetType.Expense, 2 to 1, WidgetOptions()), Triple(WidgetType.Expense, 2 to 2, WidgetOptions()), Triple(WidgetType.Budget, 4 to 2, food),
        Triple(WidgetType.Recent, 2 to 2, WidgetOptions()), Triple(WidgetType.QuickAdd, 3 to 1, WidgetOptions()),
    )

    @Test fun widgets() {
        assumeTrue(System.getProperty("roborazzi.test.record") == "true")
        for ((mode, scheme) in listOf("light" to 1, "dark" to 2)) {
            val renderer = renderer(rows, scheme)
            sheet("widgets-$mode", placed.map { (type, size, options) -> picture(renderer, type, cells(size.first, size.second), options) })
            sheet("widgets-resized-$mode", resized.map { (type, size, options) -> picture(renderer, type, cells(size.first, size.second), options) })
            sheet("widgets-sideways-$mode", placed.map { (type, size, options) -> picture(renderer, type, sideways(size.first, size.second), options) })
        }
        val empty = renderer(Snapshot(), 1)
        sheet("widgets-empty", placed.map { (type, size, _) -> picture(empty, type, cells(size.first, size.second)) })
        val over = renderer(rows.copy(budgets = rows.budgets.map { it.copy(amount = BigDecimal("12345.67".takeIf { _ -> it.isOverall } ?: "9")) }), 1)
        sheet("widgets-over", listOf(WidgetType.Budget to food, WidgetType.LockBudget to food, WidgetType.Overall to WidgetOptions()).map { (type, options) -> picture(over, type, cells(2, type.rows), options) })
    }

    @Test fun previews() {
        assumeTrue(System.getProperty("roborazzi.test.record") == "true")
        val names = mapOf(
            WidgetType.Recent to "recent", WidgetType.Insights to "insights", WidgetType.Budget to "budget", WidgetType.LockBudget to "lock_budget",
            WidgetType.Overall to "overall", WidgetType.Expense to "new_expense", WidgetType.QuickAdd to "quick_add", WidgetType.Savings to "savings",
        )
        for ((folder, scheme) in listOf("drawable-xxhdpi" to 1, "drawable-night-xxhdpi" to 2)) for (type in WidgetType.entries) {
            val options = if (type == WidgetType.Budget || type == WidgetType.LockBudget) food else WidgetOptions()
            save(picture(renderer(rows, scheme), type, cells(type.columns, type.rows), options), "widget-previews/$folder/widget_preview_${names.getValue(type)}.webp", Bitmap.CompressFormat.WEBP_LOSSLESS)
        }
    }

    @Test @Config(qualifiers = "ar-ldrtl-w411dp-h914dp-xxhdpi") fun rightToLeft() {
        assumeTrue(System.getProperty("roborazzi.test.record") == "true")
        sheet("widgets-rtl", placed.map { (type, size, options) -> picture(renderer(rows, 1), type, cells(size.first, size.second), options) })
    }
}
