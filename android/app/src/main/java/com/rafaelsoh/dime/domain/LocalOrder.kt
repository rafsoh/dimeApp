package com.rafaelsoh.dime.domain

/**
 * An order cards were dragged into (iOS `LocalOrder`): the budgets, goals and debts on the Plan tab. It's kept in the
 * settings of this device only, as ids separated by commas, apart from the data.
 */
object LocalOrder {
    fun parse(saved: String): List<String> = saved.split(',').filter { it.isNotEmpty() }

    /** [items] as [saved] has them. Those it doesn't know yet, like new ones, come after, in the order they're in. */
    fun <T> sorted(items: List<T>, saved: String, id: (T) -> String): List<T> {
        val position = parse(saved).withIndex().reversed().associate { (index, key) -> key to index }
        return if (position.isEmpty()) items else items.sortedBy { position[id(it)] ?: Int.MAX_VALUE }
    }

    /** What to save after [ordered] was dragged into place: ahead of the cards [saved] already had, which keep theirs. */
    fun saving(ordered: List<String>, saved: String): String = (ordered + parse(saved)).distinct().joinToString(",")
}
