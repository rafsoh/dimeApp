package com.rafaelsoh.dime.ui.home

import androidx.annotation.DrawableRes
import com.rafaelsoh.dime.R

/** The four tabs, in iOS order. The add button sits between Insights and Budget. */
enum class Tab(val title: String, @DrawableRes val icon: Int) {
    Log("Log", R.drawable.tab_log),
    Insights("Insights", R.drawable.tab_insights),
    Budget("Budget", R.drawable.tab_budget),
    Settings("Settings", R.drawable.tab_settings),
}
