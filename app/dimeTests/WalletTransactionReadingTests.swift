//
//  WalletTransactionReadingTests.swift
//  dimeTests
//
//  A Wallet automation's Amount arrives as text written in the payment's currency and the iPhone's region.
//  Log Apple Pay Transaction must read every way it's written, and never invent a currency.
//

@testable import dime
import XCTest

final class WalletTransactionReadingTests: XCTestCase {
    private func read(_ text: String) -> WalletTransactionReading? {
        WalletTransactionReading(text: text)
    }

    func testDollarAmountsKeepTheDefaultCurrency() {
        // "$" is shared by many currencies, so Dime's own currency for new transactions applies.
        XCTAssertEqual(read("$4.50"), WalletTransactionReading(amount: 4.5))
        XCTAssertEqual(read("$1,234.56"), WalletTransactionReading(amount: 1234.56))
        XCTAssertEqual(read("4.5"), WalletTransactionReading(amount: 4.5))
        XCTAssertEqual(read("12"), WalletTransactionReading(amount: 12))
    }

    func testCurrencySymbolsThatNameOneCurrency() {
        XCTAssertEqual(read("S$12.50"), WalletTransactionReading(amount: 12.5, currencyCode: "SGD"))
        XCTAssertEqual(read("£3.20"), WalletTransactionReading(amount: 3.2, currencyCode: "GBP"))
        XCTAssertEqual(read("US$9.99"), WalletTransactionReading(amount: 9.99, currencyCode: "USD"))
        XCTAssertEqual(read("A$7.00"), WalletTransactionReading(amount: 7, currencyCode: "AUD"))
        XCTAssertEqual(read("R$ 25,90"), WalletTransactionReading(amount: 25.9, currencyCode: "BRL"))
        XCTAssertEqual(read("RM 15.00"), WalletTransactionReading(amount: 15, currencyCode: "MYR"))
    }

    func testDecimalCommasAndGroupSeparators() {
        XCTAssertEqual(read("4,50 €"), WalletTransactionReading(amount: 4.5, currencyCode: "EUR"))
        XCTAssertEqual(read("1.234,56 €"), WalletTransactionReading(amount: 1234.56, currencyCode: "EUR"))
        XCTAssertEqual(read("1 234,56 zł"), WalletTransactionReading(amount: 1234.56, currencyCode: "PLN"))
        XCTAssertEqual(read("1\u{202F}234,56\u{00A0}€"), WalletTransactionReading(amount: 1234.56, currencyCode: "EUR"))
        XCTAssertEqual(read("CHF 1'234.50"), WalletTransactionReading(amount: 1234.5, currencyCode: "CHF"))
        XCTAssertEqual(read("₹1,23,456.00"), WalletTransactionReading(amount: 123_456, currencyCode: "INR"))
    }

    func testCurrenciesWithoutCents() {
        XCTAssertEqual(read("₩12,000"), WalletTransactionReading(amount: 12000, currencyCode: "KRW"))
        XCTAssertEqual(read("¥1,200"), WalletTransactionReading(amount: 1200))
        XCTAssertEqual(read("JPY 1,200"), WalletTransactionReading(amount: 1200, currencyCode: "JPY"))
    }

    func testCurrenciesWithThreeMinorUnits() {
        XCTAssertEqual(read("KWD 1.250"), WalletTransactionReading(amount: 1.25, currencyCode: "KWD"))
    }

    func testRefundsAreNegative() {
        XCTAssertEqual(read("-$5.00"), WalletTransactionReading(amount: 5, isRefund: true))
        XCTAssertEqual(read("−4,50 €"), WalletTransactionReading(amount: 4.5, isRefund: true, currencyCode: "EUR"))
        XCTAssertEqual(read("($5.00)"), WalletTransactionReading(amount: 5, isRefund: true))
    }

    func testTextWithoutAnAmount() {
        XCTAssertNil(read(""))
        XCTAssertNil(read("Blue Bottle Coffee"))
        XCTAssertNil(read("$0.00"))
        XCTAssertNil(read("$200,000,000.00"))
    }

    func testMerchantNote() {
        XCTAssertEqual(WalletTransactionReading.note(fromMerchant: "  Blue   Bottle\nCoffee "), "Blue Bottle Coffee")
        XCTAssertEqual(WalletTransactionReading.note(fromMerchant: nil), "")
        XCTAssertEqual(WalletTransactionReading.note(fromMerchant: String(repeating: "a", count: 80)).count, 60)
    }

    func testCardMatchesAccount() {
        let accounts = ["Cash", "Apple Card", "DBS", "Savings"]

        XCTAssertEqual(WalletTransactionReading.accountIndex(forCard: "apple card", among: accounts), 1)
        XCTAssertEqual(WalletTransactionReading.accountIndex(forCard: "DBS Visa Debit", among: accounts), 2)
        XCTAssertNil(WalletTransactionReading.accountIndex(forCard: "Amex Gold", among: accounts))
        XCTAssertNil(WalletTransactionReading.accountIndex(forCard: nil, among: accounts))
        XCTAssertNil(WalletTransactionReading.accountIndex(forCard: "", among: accounts))
    }

    func testLongestAccountNameWins() {
        let accounts = ["Card", "Apple Card"]
        XCTAssertEqual(WalletTransactionReading.accountIndex(forCard: "My Apple Card", among: accounts), 1)
    }

    func testBlankOrZeroAmountIsMissing() {
        // Wallet sometimes hands over nothing, or 0, for a payment its bank hasn't reported yet.
        XCTAssertNil(read(""))
        XCTAssertNil(read("$0.00"))
        XCTAssertTrue(WalletTransactionReading.isMissingAmount(""))
        XCTAssertTrue(WalletTransactionReading.isMissingAmount("  "))
        XCTAssertTrue(WalletTransactionReading.isMissingAmount("$0.00"))
        XCTAssertTrue(WalletTransactionReading.isMissingAmount("0,00 €"))
        // Text with no amount in it is a setup mistake, not a missing amount.
        XCTAssertFalse(WalletTransactionReading.isMissingAmount("Amount"))
        XCTAssertFalse(WalletTransactionReading.isMissingAmount("$4.50"))
    }
}
