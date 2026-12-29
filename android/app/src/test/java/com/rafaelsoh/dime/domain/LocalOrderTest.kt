package com.rafaelsoh.dime.domain

import org.junit.Assert.assertEquals
import org.junit.Test

class LocalOrderTest {
    @Test fun sortsBySavedOrderWithNewOnesLast() {
        assertEquals(listOf("c", "a", "b", "d"), LocalOrder.sorted(listOf("a", "b", "c", "d"), "c,a") { it })
        assertEquals(listOf("a", "b"), LocalOrder.sorted(listOf("a", "b"), "") { it })
    }

    /** Moving the goals still going keeps those done where they were saved. */
    @Test fun savingPartOfAListKeepsTheRest() {
        val saved = LocalOrder.saving(listOf("b", "a"), "a,b,done")
        assertEquals(listOf("b", "a", "done"), LocalOrder.sorted(listOf("a", "b", "done"), saved) { it })
    }
}
