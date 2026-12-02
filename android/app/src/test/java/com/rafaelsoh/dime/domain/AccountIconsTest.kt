package com.rafaelsoh.dime.domain

import org.junit.Assert.assertEquals
import org.junit.Test

class AccountIconsTest {
    @Test fun offersIosTwentyFourIcons() {
        assertEquals(24, AccountIcons.all.toSet().size)
        assertEquals(AccountIcons.DEFAULT, AccountIcons.all.first())
    }

    @Test fun guessesAnIconFromTheName() {
        assertEquals("creditcard", AccountIcons.guess("Visa Platinum"))
        assertEquals("banknote", AccountIcons.guess("Cash"))
        assertEquals("building.columns", AccountIcons.guess("Savings"))
        assertEquals("airplane", AccountIcons.guess("Japan trip"))
        // Whole words: "card" isn't a car.
        assertEquals("creditcard", AccountIcons.guess("Store card"))
        assertEquals("car", AccountIcons.guess("Car fund"))
        assertEquals(AccountIcons.DEFAULT, AccountIcons.guess("Joe"))
    }
}
