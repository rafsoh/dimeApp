//
//  AmountInputTests.swift
//  dimeTests
//

@testable import dime
import XCTest

final class AmountInputTests: XCTestCase {
    private let us = Locale(identifier: "en_US")
    private let germany = Locale(identifier: "de_DE")
    private let france = Locale(identifier: "fr_FR")

    func testDecimalCommaIsNotThousands() {
        XCTAssertEqual(AmountInput.parse("12,50", locale: us), 12.5)
        XCTAssertEqual(AmountInput.parse("12,50", locale: germany), 12.5)
        XCTAssertEqual(AmountInput.parse("0,5", locale: us), 0.5)
    }

    func testDecimalPoint() {
        XCTAssertEqual(AmountInput.parse("12.50", locale: us), 12.5)
        XCTAssertEqual(AmountInput.parse("12.5", locale: germany), 12.5)
        XCTAssertEqual(AmountInput.parse(".75", locale: us), 0.75)
    }

    func testGroupingAndDecimal() {
        XCTAssertEqual(AmountInput.parse("1,234.56", locale: us), 1234.56)
        XCTAssertEqual(AmountInput.parse("1.234,56", locale: germany), 1234.56)
        XCTAssertEqual(AmountInput.parse("1 234,5", locale: france), 1234.5)
        XCTAssertEqual(AmountInput.parse("1,234,567", locale: us), 1_234_567)
    }

    func testThreeDigitsAfterALoneSeparator() {
        XCTAssertEqual(AmountInput.parse("1,250", locale: us), 1250)
        XCTAssertEqual(AmountInput.parse("1.250", locale: germany), 1250)
        // The region's own decimal separator stays a decimal separator.
        XCTAssertEqual(AmountInput.parse("1,250", locale: germany), 1.25)
        XCTAssertEqual(AmountInput.parse("1.250", locale: us), 1.25)
    }

    func testWholeNumbersAndRejects() {
        XCTAssertEqual(AmountInput.parse("1250", locale: us), 1250)
        XCTAssertNil(AmountInput.parse("", locale: us))
        XCTAssertNil(AmountInput.parse("12a", locale: us))
        XCTAssertNil(AmountInput.parse("-5", locale: us))
    }

    func testSignedBalances() {
        XCTAssertEqual(AmountInput.parseSigned("-12,50", locale: us), -12.5)
        XCTAssertEqual(AmountInput.parseSigned("−1.234,56", locale: germany), -1234.56)
        XCTAssertEqual(AmountInput.parseSigned("300", locale: us), 300)
        XCTAssertNil(AmountInput.parseSigned("-", locale: us))
    }

    func testEditTextKeepsPrecisionAndRegion() {
        XCTAssertEqual(AmountInput.text(for: 12.5, locale: us), "12.5")
        XCTAssertEqual(AmountInput.text(for: 12.5, locale: germany), "12,5")
        XCTAssertEqual(AmountInput.text(for: 1234.567, locale: us), "1234.567")
        XCTAssertEqual(AmountInput.text(for: 1500, locale: us), "1500")
        // What the edit field shows reads back as the same amount.
        for amount in [0.1, 12.345, 9_999.99, 150_000] {
            XCTAssertEqual(AmountInput.parse(AmountInput.text(for: amount, locale: germany), locale: germany), amount)
            XCTAssertEqual(AmountInput.parse(AmountInput.text(for: amount, locale: us), locale: us), amount)
        }
    }

    func testEditKeepsTheLoggedCurrencyUnlessAnotherIsPicked() {
        XCTAssertEqual(TransactionEditRules.currency(stored: "EUR", chosen: nil, mainCurrency: "USD"), "EUR")
        XCTAssertNil(TransactionEditRules.currency(stored: nil, chosen: nil, mainCurrency: "USD"))
        XCTAssertNil(TransactionEditRules.currency(stored: nil, chosen: "USD", mainCurrency: "USD"))
        XCTAssertEqual(TransactionEditRules.currency(stored: nil, chosen: "eur", mainCurrency: "USD"), "EUR")
        XCTAssertEqual(TransactionEditRules.currency(stored: "EUR", chosen: "JPY", mainCurrency: "USD"), "JPY")
        XCTAssertEqual(TransactionEditRules.currency(stored: "EUR", chosen: "USD", mainCurrency: "USD"), "USD")
    }

    func testAmountsKeepTheirCurrencysDecimals() {
        XCTAssertEqual(TransactionEditRules.amount(typed: 12.5, currencyCode: "JPY"), 12)
        XCTAssertEqual(TransactionEditRules.amount(typed: 1.25, currencyCode: "KWD"), 1.25)
        XCTAssertEqual(TransactionEditRules.amount(typed: 1.234, currencyCode: "KWD"), 1.234)
        XCTAssertEqual(TransactionEditRules.amount(typed: 1.239, currencyCode: "EUR"), 1.23)
        // An untouched amount is stored exactly as it was, even with more decimals than its currency has.
        XCTAssertEqual(TransactionEditRules.amount(typed: 1.239, stored: 1.2391, isUnchanged: true, currencyCode: "EUR"), 1.2391)
        XCTAssertEqual(TransactionEditRules.amount(typed: 1.239, stored: 5, isUnchanged: false, currencyCode: "EUR"), 1.23)
    }

    func testTypingStopsAtTheCurrencysDecimals() {
        func allows(_ text: String, _ code: String, _ locale: Locale) -> Bool {
            TransactionEditRules.allowsTyping(text, after: String(text.dropLast()), currencyCode: code, locale: locale)
        }
        XCTAssertTrue(allows("12.50", "USD", us))
        XCTAssertFalse(allows("12.505", "USD", us))
        XCTAssertFalse(allows("12.5", "JPY", us))
        XCTAssertTrue(allows("1.250", "KWD", us))
        XCTAssertFalse(allows("1.2505", "KWD", us))
        XCTAssertFalse(allows("12,505", "EUR", germany))
        // Thousands separators, pastes and deleting are never blocked.
        XCTAssertTrue(allows("1,500", "JPY", us))
        XCTAssertTrue(allows("1.500", "JPY", germany))
        XCTAssertTrue(TransactionEditRules.allowsTyping("12.505", after: "", currencyCode: "USD", locale: us))
        XCTAssertTrue(TransactionEditRules.allowsTyping("12.50", after: "12.505", currencyCode: "USD", locale: us))
    }

    func testOnlyAChosenCurrencyOrOneFromMainIsRemembered() {
        XCTAssertFalse(TransactionEditRules.recordsAsLastUsed("JPY", wasChosen: false, accountCurrency: "JPY", mainCurrency: "USD"))
        XCTAssertTrue(TransactionEditRules.recordsAsLastUsed("JPY", wasChosen: true, accountCurrency: "JPY", mainCurrency: "USD"))
        XCTAssertTrue(TransactionEditRules.recordsAsLastUsed("USD", wasChosen: false, accountCurrency: "usd", mainCurrency: "USD"))
        XCTAssertTrue(TransactionEditRules.recordsAsLastUsed("EUR", wasChosen: true, accountCurrency: "USD", mainCurrency: "USD"))
    }

    func testSanitizedKeepsOnlyAnAmount() {
        XCTAssertEqual(AmountInput.sanitized("asdfasf"), "")
        XCTAssertEqual(AmountInput.sanitized("12a.5b0"), "12.50")
        XCTAssertEqual(AmountInput.sanitized("$1,234.50"), "1,234.50")
        XCTAssertEqual(AmountInput.sanitized("1 234,5 €"), "1234,5")
        XCTAssertEqual(AmountInput.sanitized("-12"), "12")
        XCTAssertEqual(AmountInput.sanitized("-12", allowsNegative: true), "-12")
        XCTAssertEqual(AmountInput.sanitized("−12", allowsNegative: true), "-12")
        XCTAssertEqual(AmountInput.sanitized("1-2", allowsNegative: true), "12")
        // Arabic-Indic digits and separators become ones `parse` reads.
        XCTAssertEqual(AmountInput.sanitized("١٢٫٥٠"), "12.50")
        XCTAssertEqual(AmountInput.parse(AmountInput.sanitized("١٢٫٥٠")), 12.5)
    }
}
