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

    func testEditKeepsTheLoggedCurrencyUnlessTheAccountChanges() {
        XCTAssertEqual(TransactionEditRules.currency(stored: "EUR", accountChanged: false, newAccountCurrency: "USD"), "EUR")
        XCTAssertNil(TransactionEditRules.currency(stored: nil, accountChanged: false, newAccountCurrency: "USD"))
        XCTAssertEqual(TransactionEditRules.currency(stored: "EUR", accountChanged: true, newAccountCurrency: "JPY"), "JPY")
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
