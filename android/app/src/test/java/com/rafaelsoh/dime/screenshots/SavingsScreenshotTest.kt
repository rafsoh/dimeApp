package com.rafaelsoh.dime.screenshots

import androidx.compose.foundation.layout.Box
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.rafaelsoh.dime.R
import com.rafaelsoh.dime.data.db.Account
import com.rafaelsoh.dime.data.db.AccountKind
import com.rafaelsoh.dime.domain.currency.CurrencyConverter
import com.rafaelsoh.dime.domain.savingsProgress
import com.rafaelsoh.dime.ui.components.GlassIconButton
import com.rafaelsoh.dime.ui.home.CustomTabBar
import com.rafaelsoh.dime.ui.home.Tab
import com.rafaelsoh.dime.ui.plan.PlanSection
import com.rafaelsoh.dime.ui.plan.SavingsContent
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import java.math.BigDecimal

@RunWith(AndroidJUnit4::class)
@Config(sdk = [36], qualifiers = PHONE)
class SavingsScreenshotTest {
    @Test fun goals() = capture("goals", PlanSection.Goals, listOf(
        Account(name = "Summer Trip", kind = AccountKind.Goal, startingBalance = BigDecimal(620), targetAmount = BigDecimal(1000)),
        Account(name = "Emergency Fund", kind = AccountKind.Goal, startingBalance = BigDecimal(1200), targetAmount = BigDecimal(1200)),
    ))

    @Test fun debts() = capture("debts", PlanSection.Debts, listOf(
        Account(name = "Car Loan", kind = AccountKind.Debt, startingBalance = BigDecimal(-2800), targetAmount = BigDecimal(5000),
            interestRate = BigDecimal(6), paymentAmount = BigDecimal(240)),
        Account(name = "Credit Card", kind = AccountKind.Debt, targetAmount = BigDecimal(800)),
    ))

    private fun capture(name: String, section: PlanSection, accounts: List<Account>) {
        val converter = CurrencyConverter("USD", null)
        val progress = accounts.map { savingsProgress(it, emptyList(), converter, Samples.NOW, Samples.ZONE) }
        screenshot(name) {
            Box {
                SavingsContent(section, {}, progress, true, false, "USD", true, Samples.NOW, Samples.ZONE, {}) {
                    GlassIconButton(R.drawable.ic_sf_plus, section.newLabel, {})
                }
                CustomTabBar(Tab.Budget, {}, {}, Modifier.align(Alignment.BottomCenter))
            }
        }
    }
}
