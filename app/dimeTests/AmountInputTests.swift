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
        XCTAssertEqual(AmountInput.text(for: 93.7, currencyCode: "USD", locale: us), "93.70")
        XCTAssertEqual(AmountInput.text(for: 93.7, currencyCode: "EUR", locale: germany), "93,70")
        XCTAssertEqual(AmountInput.text(for: 1500, currencyCode: "USD", locale: us), "1500")
        XCTAssertEqual(AmountInput.text(for: 12.345, currencyCode: "USD", locale: us), "12.345")
        XCTAssertEqual(AmountInput.text(for: 1500, currencyCode: "JPY", locale: us), "1500")
        // What the edit field shows reads back as the same amount.
        for amount in [0.1, 12.345, 9_999.99, 150_000] {
            XCTAssertEqual(AmountInput.parse(AmountInput.text(for: amount, locale: germany), locale: germany), amount)
            XCTAssertEqual(AmountInput.parse(AmountInput.text(for: amount, locale: us), locale: us), amount)
        }
    }

    func testEditTextReadsBackInRegionsWithTheirOwnDigits() {
        for id in ["ar_EG@numbers=arab", "ar_SA@numbers=arab", "fa_IR@numbers=arabext", "bn_BD@numbers=beng", "mr_IN@numbers=deva"] {
            let locale = Locale(identifier: id)
            XCTAssertEqual(AmountInput.text(for: 1234.5, locale: locale), "1234.5", id)
            XCTAssertEqual(AmountInput.text(for: 93.7, currencyCode: "USD", locale: locale), "93.70", id)
            XCTAssertEqual(AmountInput.parse(AmountInput.text(for: 1234.5, locale: locale), locale: locale), 1234.5, id)
            XCTAssertEqual(AmountInput.parseSigned(AmountInput.text(for: -20.5, locale: locale), locale: locale), -20.5, id)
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
        func trimmed(_ text: String, _ code: String, _ locale: Locale) -> String {
            TransactionEditRules.trimmingDecimals(text, currencyCode: code, locale: locale)
        }
        XCTAssertEqual(trimmed("12.", "USD", us), "12.")
        XCTAssertEqual(trimmed("12.50", "USD", us), "12.50")
        XCTAssertEqual(trimmed("12.505", "USD", us), "12.50")
        XCTAssertEqual(trimmed("12.5", "JPY", us), "12")
        XCTAssertEqual(trimmed("1.2505", "KWD", us), "1.250")
        XCTAssertEqual(trimmed("12,505", "EUR", germany), "12,50")
        // Thousands separators stay.
        XCTAssertEqual(trimmed("1,500", "JPY", us), "1,500")
        XCTAssertEqual(trimmed("1.500", "JPY", germany), "1.500")
    }

    func testLargeAmountsAreStoredExactly() {
        for amount in [1_000_000, 10_000_000, 150_000_000, 1_000_000_000, 99_999_999_999] as [Double] {
            for code in ["IDR", "USD", "JPY", "KWD"] {
                XCTAssertEqual(TransactionEditRules.amount(typed: amount, currencyCode: code), amount, code)
            }
        }
        XCTAssertEqual(TransactionEditRules.amount(typed: 10_000_000.29, currencyCode: "USD"), 10_000_000.29)
        XCTAssertEqual(TransactionEditRules.amount(typed: 0.29, currencyCode: "USD"), 0.29)
        // Too long to be an amount: it can't be saved, and doesn't crash.
        XCTAssertEqual(TransactionEditRules.amount(typed: 99_999_999_999_999_999, currencyCode: "USD"), 0)
        XCTAssertEqual(AmountEntry.truncated(1e30, fractionDigits: 2), 1e30, accuracy: 1e20)
    }

    func testArabicDecimalsAreNotThousands() {
        let kuwait = Locale(identifier: "ar_KW@numbers=arab")
        let typed = AmountInput.sanitized("١٫٢٣٤")
        XCTAssertEqual(AmountInput.parse(typed, locale: kuwait), 1.234)
        XCTAssertEqual(TransactionEditRules.trimmingDecimals("12.505", currencyCode: "EGP", locale: kuwait), "12.50")
    }

    func testSearchPutsTheObviousCurrencyFirst() {
        let list = [("CHE", "WIR Euro", "CHE"), ("EUR", "Euro", "€"), ("AUD", "Australian Dollar", "A$"), ("USD", "US Dollar", "$"), ("JPY", "Japanese Yen", "¥")]
            .map { (code: $0.0, name: $0.1, symbol: $0.2) }
        XCTAssertEqual(CurrencySearch.matches("euro", in: list, preferred: []), ["EUR", "CHE"])
        XCTAssertEqual(CurrencySearch.matches("€", in: list, preferred: []), ["EUR"])
        XCTAssertEqual(CurrencySearch.matches("jp", in: list, preferred: []), ["JPY"])
        XCTAssertEqual(CurrencySearch.matches("dollar", in: list, preferred: []), ["AUD", "USD"])
        XCTAssertEqual(CurrencySearch.matches("dollar", in: list, preferred: ["USD"]), ["USD", "AUD"])
        XCTAssertTrue(CurrencySearch.matches("zzz", in: list, preferred: []).isEmpty)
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

    func testPointsInACurrencySymbolAreDropped() {
        XCTAssertEqual(AmountInput.sanitized("\u{200F}12.50\u{00A0}د.إ.\u{200F}"), "12.50")
        XCTAssertEqual(AmountInput.sanitized("١٢٫٥٠٠ د.ك."), "12.500")
        XCTAssertEqual(AmountInput.sanitized("12,50 kr."), "12,50")
        XCTAssertEqual(AmountInput.sanitized("Rs. 1,250.50"), "1,250.50")
        XCTAssertEqual(AmountInput.sanitized("-Rs. 12.50", allowsNegative: true), "-12.50")
        XCTAssertEqual(AmountInput.sanitized("B/. 12.50"), "12.50")
        XCTAssertEqual(AmountInput.sanitized("Rs.500"), "500")
        XCTAssertEqual(AmountInput.sanitized("kr.12,50"), "12,50")
        // The number's own stay.
        XCTAssertEqual(AmountInput.sanitized("USD .75"), ".75")
        XCTAssertEqual(AmountInput.sanitized("12. USD"), "12.")
        XCTAssertEqual(AmountInput.parse(AmountInput.sanitized("12.50 د.إ."), locale: us), 12.5)
    }

    private func total(_ text: String, _ code: String = "USD", _ locale: Locale? = nil) -> Double? {
        AmountSum.value(text, currencyCode: code, locale: locale ?? us)
    }

    func testSumsAreWorkedOut() {
        XCTAssertEqual(total("86.40/3"), 28.8)
        XCTAssertEqual(total("12+4.50"), 16.5)
        XCTAssertEqual(total("2+3*4"), 14)
        XCTAssertEqual(total("10-2.5"), 7.5)
        XCTAssertEqual(total("10÷4×2−1"), 4)
        XCTAssertEqual(total("20*1.0825"), 21.65)
        XCTAssertEqual(total("1,250+1"), 1251)
        XCTAssertEqual(total("86,40/3", "EUR", germany), 28.8)
        XCTAssertEqual(total("1000/3", "JPY"), 333)
        // An operator still waiting for its number changes nothing yet.
        XCTAssertEqual(total("12+"), 12)
        // A plain number is read exactly as before.
        XCTAssertEqual(total("12.505"), 12.505)
        XCTAssertNil(total(""))
    }

    func testSumsThatCannotBeAnAmount() {
        XCTAssertEqual(AmountSum.total("5/0", currencyCode: "USD", locale: us), .failure(.divisionByZero))
        XCTAssertEqual(AmountSum.total("5-9", currencyCode: "USD", locale: us), .failure(.negative))
        XCTAssertEqual(AmountSum.total("99999999*9", currencyCode: "USD", locale: us), .failure(.tooLarge))
        // Too many digits is refused, never cut short to a wrong total.
        XCTAssertEqual(AmountSum.total("1234567890+1", currencyCode: "USD", locale: us), .failure(.tooLarge))
        XCTAssertNil(total("5/0"))
    }

    func testSanitizedKeepsASum() {
        func clean(_ text: String, _ code: String = "USD", stored: String = "") -> String {
            AmountSum.sanitized(text, currencyCode: code, stored: stored, locale: us)
        }
        XCTAssertEqual(clean("86.40 / 3"), "86.40/3")
        XCTAssertEqual(clean("12+*"), "12*")
        XCTAssertEqual(clean("-12"), "12")
        XCTAssertEqual(clean("a5+b6"), "5+6")
        XCTAssertEqual(clean("1.239+1.239"), "1.23+1.23")
        XCTAssertEqual(clean("20*1.08257"), "20*1.0825")
        XCTAssertEqual(clean("12.50+3.75", "JPY"), "12+3")
        XCTAssertEqual(clean("1.234567", stored: "1.234567"), "1.234567")
        XCTAssertEqual(clean("86.40/3="), "28.80")
        XCTAssertEqual(clean("5*3="), "15")
        XCTAssertEqual(clean("5/0="), "5/0")
        XCTAssertEqual(clean("12="), "12")
    }

    /// Settings' two number entry examples both end on 12.50, and get there differently.
    func testNumberEntryExamples() {
        func steps(_ type: NumberEntryType) -> [String] {
            (0 ... type.exampleKeys.count).map(type.exampleAmount(afterKeys:))
        }
        XCTAssertEqual(steps(.automaticDecimal), ["0.00", "0.01", "0.12", "1.25", "12.50"])
        XCTAssertEqual(steps(.manualDecimal), ["0", "1", "12", "12.", "12.5", "12.50"])
    }
}
