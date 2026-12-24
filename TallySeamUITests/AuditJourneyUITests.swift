import XCTest
import UIKit

/// A new person's journey on the real (on-disk) store of a fresh install, with edge cases at each step.
/// The workflow uninstalls the app before this class runs, so the first test sees a true first launch.
/// Tests run in name order and build on each other's data. Only synthetic data is typed.
final class AuditJourneyUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    // MARK: 1. First launch and empty states

    @MainActor func test01_FirstLaunchAndEmptyStates() throws {
        let a = Auditor(test: self, prefix: "j1", arguments: [])
        defer { a.attachLog() }
        a.launch()
        a.settle(2)
        let welcome = a.app.staticTexts["Welcome to TallySeam"]
        if welcome.waitForExistence(timeout: 20) {
            a.log(.pass, "First launch shows the welcome guide.")
        } else {
            a.log(.issue, "First launch did not show the welcome guide.")
        }
        a.shot("welcome")
        a.audit(screen: "Welcome", nodes: a.nodes())
        if a.tapLabel("Get started") {
            a.shot("choose")
            a.audit(screen: "Choosing what to set up", nodes: a.nodes())
            // Quick Setup is chosen: name and currency, goals, payment methods, budget.
            for page in ["personal", "goals"] {
                a.tapLabel("Continue")
                a.shot(page)
                a.audit(screen: "Getting Started, \(page)", nodes: a.nodes())
            }
            a.tapLabel("Continue")
            a.shot("payment-step")
            a.audit(screen: "Payment step", nodes: a.nodes())
            for name in ["Cash", "Debit Card", "Credit Card"] { a.tapLabel(name, pages: 2, required: false) }
            a.shot("payment-step-selected")
            a.tapLabel("Continue")
            a.shot("budget")
            a.audit(screen: "Getting Started, budget", nodes: a.nodes())
            a.tapLabel("Continue")
            a.shot("finish")
            a.audit(screen: "Getting Started, finish", nodes: a.nodes())
            a.tapLabel("Explore Home")
        }
        if a.app.tabBars.firstMatch.waitForExistence(timeout: 10) {
            a.log(.pass, "Guide finished; tabs visible.")
        } else {
            a.log(.issue, "Tabs did not appear after the guide.")
        }
        a.dismissCelebration()
        a.shot("home-empty")
        a.audit(screen: "Home (empty)", nodes: a.nodes())
        a.swipeUpGently(); a.swipeUpGently()
        a.shot("home-empty-lower")
        a.scrollToTop()

        // Every tab and Settings screen with no data.
        let crawler = Crawler(a: a, deadline: Date().addingTimeInterval(5 * 60), maxDepth: 2)
        for tab in ["Home", "Transactions", "Import", "Reports", "Settings"] { crawler.crawlTab(tab) }
        a.log(.info, "Empty-state crawl: \(crawler.visited.count) screens, \(crawler.taps) taps.")
        if !crawler.deadEnds.isEmpty { a.log(.note, "Empty-state taps with no visible result: \(crawler.deadEnds.prefix(40).joined(separator: " | "))") }

        // Relaunch: the guide must not come back.
        a.app.terminate()
        a.launch()
        if a.app.staticTexts["Welcome to TallySeam"].waitForExistence(timeout: 4) {
            a.log(.issue, "The welcome guide shows again on the second launch.")
        } else {
            a.log(.pass, "Second launch goes straight to the app.")
        }
    }

    // MARK: 2. Quick Add keypad edges

    @MainActor func test02_QuickAddEdges() throws {
        let a = Auditor(test: self, prefix: "j2", arguments: [])
        defer { a.attachLog() }
        a.launch()
        _ = a.openTab("Home")
        guard a.tapLabel("Add") else { return }
        guard a.app.navigationBars["Quick Add"].waitForExistence(timeout: 8) else {
            a.log(.issue, "Quick Add did not open from Home > Add.")
            a.shot("quick-add-missing")
            return
        }
        a.shot("quick-add-open")
        a.audit(screen: "Quick Add", nodes: a.nodes())
        // By identifier: until an amount is typed the button says "Enter an Amount", not "Save".
        let save = a.app.buttons["quickAdd.save"].firstMatch
        a.log(save.exists && !save.isEnabled ? .pass : .issue,
              "Quick Add Save with no amount: exists=\(save.exists) enabled=\(save.exists && save.isEnabled).")
        // Quick Add's amount is a text field typed with the iPhone number pad (label "Amount in <currency>").
        let amount = a.app.textFields["quickAdd.amount"].firstMatch
        func key(_ k: String) {
            guard amount.exists else { a.log(.issue, "No Amount field in Quick Add."); return }
            if !a.app.keyboards.firstMatch.exists { amount.tap() }
            switch k {
            case "Delete": amount.typeText(XCUIKeyboardKey.delete.rawValue)
            case "Decimal point": amount.typeText(".")
            default: amount.typeText(k)
            }
        }
        func amountValue() -> String { (amount.value as? String) ?? "?" }

        key("0")
        a.log(.info, "After '0': amount '\(amountValue())', Save enabled=\(save.isEnabled).")
        if save.isEnabled { a.log(.issue, "Quick Add allows saving a zero amount.") }
        key("0"); key("0")
        a.log(.info, "After '000': amount '\(amountValue())'.")
        for _ in 0..<5 { key("Delete") }
        key("Decimal point"); key("Decimal point"); key("5")
        a.log(.info, "After '..5': amount '\(amountValue())'.")
        key("1"); key("2"); key("3")
        a.log(.info, "After '..5123' (more than two decimals): amount '\(amountValue())'.")
        a.shot("quick-add-decimals")
        for _ in 0..<8 { key("Delete") }
        for _ in 0..<16 { key("9") }
        a.log(.info, "After sixteen 9s: amount '\(amountValue())', Save enabled=\(save.isEnabled).")
        a.shot("quick-add-sixteen-nines")
        for _ in 0..<20 { key("Delete") }
        a.log(.info, "After deleting everything: amount '\(amountValue())', Save enabled=\(save.isEnabled).")

        // A normal expense: 12.50, first category.
        key("1"); key("2"); key("Decimal point"); key("5"); key("0")
        a.log(.info, "Keyboard up with the amount: \(a.app.keyboards.firstMatch.exists).")
        a.shot("quick-add-keyboard")
        a.dismissKeyboard()
        let grid = a.app.buttons.matching(NSPredicate(format: "label IN %@", ["Groceries", "Dining", "Food & Dining", "Food", "Shopping", "Transport", "Transportation"])).firstMatch
        if grid.exists { grid.tap(); a.log(.info, "Picked category \(grid.label).") } else { a.log(.note, "No common category shortcut found in Quick Add.") }
        a.shot("quick-add-ready")
        if save.isEnabled {
            save.tap()
            a.settle(1.5)
            a.checkAlive(after: "saving a Quick Add expense")
            a.shot("quick-add-saved")
            let confirmation = a.app.staticTexts.matching(NSPredicate(format: "label CONTAINS '12.50'")).firstMatch
            a.log(confirmation.exists ? .pass : .note, "Saved 12.50 expense; confirmation shows the amount: \(confirmation.exists).")
            if a.app.buttons["Done"].exists { a.app.buttons["Done"].firstMatch.tap() }
        } else {
            a.log(.issue, "Save stayed disabled for 12.50.")
            a.back()
        }
        a.settle(1)
        a.dismissCelebration()

        // Income through Quick Add.
        if a.openTab("Transactions") {
            let add = a.app.buttons["Add transaction"].firstMatch
            if add.waitForExistence(timeout: 5) {
                add.press(forDuration: 1.2)
                a.settle(1)
                // On a busy simulator a hold can end as a tap, which opens Quick Add. Then it is closed and held again.
                if a.app.navigationBars["Quick Add"].exists {
                    a.log(.info, "Holding Add opened Quick Add instead of its menu.")
                    a.back(); a.confirmDiscard()
                    add.press(forDuration: 2)
                    a.settle(1)
                }
                a.shot("add-menu")
                if a.tapLabel("Quick Add Income", pages: 0) {
                    for k in ["2", "5", "0", "0"] { key(k) }
                    a.shot("quick-add-income")
                    let saveIncome = a.app.buttons["quickAdd.save"].firstMatch
                    a.log(.info, "Quick Add income 2,500: '\(saveIncome.label)' enabled=\(saveIncome.isEnabled).")
                    if saveIncome.isEnabled { saveIncome.tap(); a.settle(1.5) }
                    a.shot("quick-add-income-after-save")
                    if let s = a.readAndDismissAlert(context: "income-save") { a.log(.info, "Saving income shows: \(s)") }
                    if a.app.buttons["Done"].exists { a.app.buttons["Done"].firstMatch.tap() }
                    a.settle(1)
                    if a.app.navigationBars["Quick Add"].exists {
                        a.log(.issue, "Quick Add income did not save or close after tapping Save (no category chosen).")
                        a.back(); a.confirmDiscard()
                    }
                }
                a.dismissCelebration()
                add.press(forDuration: 1.2)
                a.settle(1)
                if a.app.navigationBars["Quick Add"].exists {
                    a.back(); a.confirmDiscard()
                    add.press(forDuration: 2)
                    a.settle(1)
                }
                if a.app.buttons["Transfer"].firstMatch.waitForExistence(timeout: 2), a.tapLabel("Transfer", pages: 0, required: false) {
                    a.shot("quick-add-transfer")
                    a.audit(screen: "Quick Add transfer", nodes: a.nodes())
                    for k in ["4", "0"] { key(k) }
                    let saveTransfer = a.app.buttons["quickAdd.save"].firstMatch
                    a.log(.info, "Transfer with default accounts: Save enabled=\(saveTransfer.isEnabled).")
                    a.shot("quick-add-transfer-filled")
                    a.back()
                    a.confirmDiscard()
                }
            } else {
                a.log(.issue, "No Add transaction button on Transactions.")
            }
            a.settle(1)
            a.shot("transactions-after-quick-add")
            a.audit(screen: "Transactions (2 entries)", nodes: a.nodes())
        }
    }

    // MARK: 3. Full editor validation, edit, duplicate, search, delete

    @MainActor func test03_FullEditorEdges() throws {
        let a = Auditor(test: self, prefix: "j3", arguments: [])
        defer { a.attachLog() }
        a.launch()
        guard a.openTab("Transactions") else { return }

        func openFullEditor() -> Bool {
            let add = a.app.buttons["Add transaction"].firstMatch
            guard add.waitForExistence(timeout: 5) else { return false }
            add.press(forDuration: 1.2)
            a.settle(1)
            return a.tapLabel("Full Editor", pages: 0)
        }
        guard openFullEditor() else { return }
        a.shot("editor-empty")
        a.audit(screen: "Full editor", nodes: a.nodes())
        let save = a.app.buttons["editor.save"].firstMatch
        a.log(.info, "Full editor Save with nothing filled: enabled=\(save.exists && save.isEnabled).")
        if save.exists && save.isEnabled {
            save.tap(); a.settle(1)
            if let s = a.readAndDismissAlert(context: "empty-save") { a.log(.info, "Saving an empty form shows: \(s)") } else {
                a.log(.issue, "Saving an empty form gave no message (and may have saved).")
                a.shot("empty-save-result")
                if !a.app.buttons["editor.save"].exists && openFullEditor() == false { return }
            }
        }

        let amountField = a.app.textFields["0.00"].firstMatch
        let titleField = a.app.textFields["Title"].firstMatch
        for (input, label) in [("abc", "letters"), ("-5", "negative"), ("1e5", "exponent"), ("12.345", "three decimals"),
                               ("100000000000.01", "above the limit"), ("0", "zero"), ("1,234.56", "grouping comma"),
                               ("12,34", "decimal comma"), ("$12.50", "currency symbol"), (" 12.50 ", "spaces"),
                               ("12.3.4", "two points"), ("0.001", "under a cent")] {
            guard amountField.exists else { a.log(.issue, "No amount field in the full editor."); break }
            a.replaceText(in: amountField, with: input)
            let shown = (amountField.value as? String) ?? "?"
            if titleField.exists, (titleField.value as? String ?? "").isEmpty || (titleField.value as? String) == "Title" {
                a.replaceText(in: titleField, with: "Edge test")
            }
            a.dismissKeyboard()
            let canSave = save.exists && save.isEnabled
            var outcome = "Save disabled"
            if canSave {
                save.tap(); a.settle(1.2)
                if let s = a.readAndDismissAlert(context: label) { outcome = "message: \(s)" } else if !save.exists {
                    outcome = "SAVED"
                    a.log(.issue, "Full editor saved amount '\(input)' (\(label)) without a message; field showed '\(shown)'.")
                    a.shot("saved-\(label)")
                    guard openFullEditor() else { return }
                } else { outcome = "nothing visible happened" }
            }
            a.log(.info, "Amount '\(input)' (\(label)): field shows '\(shown)'; \(outcome).")
        }

        // A valid entry with a long, emoji and right-to-left title.
        let longTitle = "Edge ✨ عربى " + String(repeating: "Long title ", count: 20)
        if amountField.exists { a.replaceText(in: amountField, with: "45.67") }
        if titleField.exists { a.replaceText(in: titleField, with: longTitle) }
        let merchant = a.app.textFields["Merchant (optional)"].firstMatch
        if merchant.exists { a.replaceText(in: merchant, with: "Synthetic Store") }
        a.dismissKeyboard()
        a.shot("editor-valid")
        if save.exists && save.isEnabled {
            save.tap(); a.settle(1.5)
            if let s = a.readAndDismissAlert(context: "valid-save") { a.log(.issue, "Valid 45.67 entry refused: \(s)"); a.back() }
        } else { a.log(.issue, "Save disabled for a valid 45.67 entry."); a.back() }
        a.dismissCelebration()
        a.settle(1)
        a.shot("list-after-long-title")
        a.audit(screen: "Transactions (long title)", nodes: a.nodes())

        // Search.
        let search = a.app.searchFields.firstMatch
        if !search.exists { a.app.swipeDown(); a.settle(0.6) }
        if search.waitForExistence(timeout: 3) {
            search.tap(); search.typeText("Synthetic"); a.settle(1.2)
            a.shot("search-hit")
            let hit = a.app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Edge' OR label CONTAINS 'Synthetic'")).firstMatch
            a.log(hit.exists ? .pass : .issue, "Search for the merchant finds the entry: \(hit.exists).")
            search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 9) + "zzqqxx"); a.settle(1.2)
            a.shot("search-no-results")
            a.audit(screen: "Search, no results", nodes: a.nodes())
            // iOS 26 search has no Cancel button: clear the text so the whole list shows again.
            search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12))
            if a.app.buttons["Cancel"].exists { a.app.buttons["Cancel"].firstMatch.tap() }
            a.dismissKeyboard()
            a.settle(1)
        } else { a.log(.issue, "No search field on Transactions.") }

        // Filters.
        if a.app.buttons["Filters"].exists {
            a.app.buttons["Filters"].firstMatch.tap(); a.settle(1.2)
            a.shot("filters")
            a.audit(screen: "Filters", nodes: a.nodes())
            a.back()
        }

        // Open the long entry, then edit, duplicate and delete it from the context menu.
        let row = a.app.buttons.matching(NSPredicate(format: "label CONTAINS 'Synthetic'")).firstMatch
        let cellRow = a.app.cells.containing(NSPredicate(format: "label CONTAINS 'Synthetic'")).firstMatch
        let target = row.exists ? row : cellRow
        if target.exists {
            target.tap(); a.settle(1.5)
            a.shot("detail-long-title")
            a.audit(screen: "Transaction detail", nodes: a.nodes())
            a.back()
            target.press(forDuration: 1.3); a.settle(1)
            a.shot("context-menu")
            if a.tapLabel("Edit", pages: 0, required: false) {
                a.shot("edit-form")
                if amountField.exists { a.replaceText(in: amountField, with: "46.00"); a.dismissKeyboard() }
                if save.exists && save.isEnabled { save.tap(); a.settle(1.2) } else { a.back() }
                let edited = a.app.staticTexts.matching(NSPredicate(format: "label CONTAINS '46.00'")).firstMatch
                a.log(edited.exists ? .pass : .note, "Edited amount 46.00 visible in the list: \(edited.exists).")
            }
            target.press(forDuration: 1.3); a.settle(1)
            if a.tapLabel("Duplicate", pages: 0, required: false) {
                a.shot("duplicate-form")
                if save.exists && save.isEnabled { save.tap(); a.settle(1.2) } else { a.back() }
            }
            let copies = a.app.buttons.matching(NSPredicate(format: "label CONTAINS 'Synthetic'")).count
            a.log(.info, "Rows with the long title after duplicate: \(copies).")
            // Delete with a swipe.
            let swipeTarget = a.app.cells.containing(NSPredicate(format: "label CONTAINS 'Synthetic'")).firstMatch
            if swipeTarget.exists {
                swipeTarget.swipeLeft(); a.settle(0.8)
                a.shot("swipe-delete")
                if a.app.buttons["Delete"].exists {
                    a.app.buttons["Delete"].firstMatch.tap(); a.settle(1)
                    a.shot("delete-confirmation")
                    let confirm = a.app.buttons.matching(NSPredicate(format: "label == 'Delete'")).allElementsBoundByIndex.last
                    if let confirm, confirm.exists { confirm.tap(); a.settle(1.2) }
                    let after = a.app.buttons.matching(NSPredicate(format: "label CONTAINS 'Synthetic'")).count
                    a.log(after < copies ? .pass : .issue, "Swipe delete: rows \(copies) -> \(after).")
                }
            }
        } else { a.log(.issue, "The saved long-title entry is not in the list.") }
        a.shot("transactions-end")
    }

    // MARK: 4. Settings data: categories, payment methods, budgets, bills and the rest

    @MainActor func test04_SettingsEntities() throws {
        let a = Auditor(test: self, prefix: "j4", arguments: [])
        defer { a.attachLog() }
        a.launch()
        guard a.openTab("Settings") else { return }
        a.shot("settings")

        // Categories.
        if a.tapLabel("Categories") {
            a.shot("categories")
            let add = a.app.buttons["Add category"].firstMatch
            if add.exists {
                add.tap(); a.settle(1)
                a.shot("categories-add-menu")
                a.tapLabel("Expense Category", pages: 0, required: false)
                a.shot("category-form")
                a.audit(screen: "New category", nodes: a.nodes())
                let save = a.app.navigationBars.buttons["Save"].firstMatch
                a.log(.info, "New category Save with empty name: enabled=\(save.exists && save.isEnabled).")
                let name = a.app.textFields["Name"].firstMatch
                if name.exists {
                    a.replaceText(in: name, with: "   ")
                    a.log(save.isEnabled ? .issue : .pass, "Category name of spaces only: Save enabled=\(save.isEnabled).")
                    a.replaceText(in: name, with: "Groceries")
                    if save.isEnabled {
                        save.tap(); a.settle(1)
                        if let s = a.readAndDismissAlert(context: "dup-category") { a.log(.info, "Duplicate category name 'Groceries': \(s)") }
                        else if !save.exists { a.log(.note, "A second category named 'Groceries' was accepted (two with the same name).") }
                    }
                    if save.exists {
                        a.replaceText(in: name, with: String(repeating: "Very long category name ", count: 5))
                        a.dismissKeyboard()
                        if save.isEnabled { save.tap(); a.settle(1) }
                        _ = a.readAndDismissAlert(context: "long-category")
                    }
                }
                if save.exists { a.back() }
                a.shot("categories-after")
                a.audit(screen: "Categories after adds", nodes: a.nodes())
            }
            a.back()
        }

        // Payment methods.
        if a.tapLabel("Payment Methods") {
            a.shot("payment-methods")
            let add = a.app.buttons["Add payment method"].firstMatch
            if add.exists {
                add.tap(); a.settle(1)
                a.tapLabel("Add One", pages: 0, required: false)
                a.shot("payment-method-form")
                a.audit(screen: "New payment method", nodes: a.nodes())
                let save = a.app.navigationBars.buttons["Save"].firstMatch
                let name = a.app.textFields["Name (e.g. Wells Fargo Debit)"].firstMatch
                let last4 = a.app.textFields["Last 4 digits (optional)"].firstMatch
                if name.exists { a.replaceText(in: name, with: "Test Debit") }
                if last4.exists {
                    a.replaceText(in: last4, with: "12a45678")
                    a.log(.info, "Last-4 field after typing '12a45678': '\((last4.value as? String) ?? "?")'.")
                }
                a.dismissKeyboard()
                a.shot("payment-method-filled")
                if save.exists && save.isEnabled {
                    save.tap(); a.settle(1)
                    if let s = a.readAndDismissAlert(context: "pm-save") { a.log(.info, "Payment method with bad last 4: \(s)")
                        if last4.exists { a.replaceText(in: last4, with: "1234"); a.dismissKeyboard() }
                        if save.isEnabled { save.tap(); a.settle(1) }
                    }
                }
                if save.exists { a.back() }
            }
            a.shot("payment-methods-after")
            a.back()
        }

        // Budgets.
        if a.tapLabel("Budgets") {
            a.shot("budgets-empty")
            a.audit(screen: "Budgets", nodes: a.nodes())
            let add = a.app.buttons["Add budget"].firstMatch
            if add.exists {
                add.tap(); a.settle(1.2)
                a.shot("budget-form")
                a.audit(screen: "New budget", nodes: a.nodes())
                let save = a.app.navigationBars.buttons["Save"].firstMatch
                let amount = a.app.textFields["Amount"].firstMatch
                for input in ["0", "-50", "abc", "99999999999999"] where amount.exists {
                    a.replaceText(in: amount, with: input)
                    a.dismissKeyboard()
                    let enabled = save.exists && save.isEnabled
                    var outcome = "Save disabled"
                    if enabled {
                        save.tap(); a.settle(1)
                        if let s = a.readAndDismissAlert(context: "budget-\(input)") { outcome = "message: \(s)" } else if !save.exists {
                            outcome = "SAVED"
                            a.log(.issue, "Budget saved with amount '\(input)'.")
                            add.tap(); a.settle(1.2)
                        }
                    }
                    a.log(.info, "Budget amount '\(input)': field '\((amount.value as? String) ?? "?")'; \(outcome).")
                }
                if amount.exists { a.replaceText(in: amount, with: "300"); a.dismissKeyboard() }
                if save.exists && save.isEnabled { save.tap(); a.settle(1.2) }
                _ = a.readAndDismissAlert(context: "budget-300")
                if save.exists { a.back() }
                a.shot("budgets-after")
            }
            for screen in ["Daily Allowance", "Savings Goals", "Cash-Flow Forecast"] where a.tapLabel(screen, required: false) {
                a.shot(screen)
                a.audit(screen: "\(screen) (new user)", nodes: a.nodes())
                a.back()
            }
            a.back()
        }

        // Bills.
        if a.tapLabel("Recurring Bills") {
            let add = a.app.buttons["Add bill"].firstMatch
            if add.exists {
                add.tap(); a.settle(1.2)
                a.shot("bill-form")
                a.audit(screen: "New bill", nodes: a.nodes())
                let save = a.app.navigationBars.buttons["Save"].firstMatch
                a.log(.info, "New bill Save with empty name: enabled=\(save.exists && save.isEnabled).")
                let name = a.app.textFields["Name (e.g. Rent, Phone)"].firstMatch
                let amount = a.app.textFields["Expected amount (optional)"].firstMatch
                if name.exists { a.replaceText(in: name, with: "Rent") }
                if amount.exists { a.replaceText(in: amount, with: "-1200") }
                a.dismissKeyboard()
                if save.isEnabled {
                    save.tap(); a.settle(1)
                    if let s = a.readAndDismissAlert(context: "bill-negative") { a.log(.info, "Bill amount -1200: \(s)") }
                    else if !save.exists { a.log(.issue, "Bill saved with a negative amount -1200.") }
                }
                if save.exists, amount.exists { a.replaceText(in: amount, with: "1200"); a.dismissKeyboard(); if save.isEnabled { save.tap(); a.settle(1) } }
                _ = a.readAndDismissAlert(context: "bill")
                if save.exists { a.back() }
                a.shot("bills-after")
                a.audit(screen: "Recurring Bills", nodes: a.nodes())
            }
            a.back()
        }

        // The other lists: open the add form, check it, close it.
        for (row, addLabel) in [("Investments", "Add"), ("Splits", "Add"), ("Subscriptions", "Add")] where a.tapLabel(row) {
            a.shot(row)
            a.audit(screen: row, nodes: a.nodes())
            let plus = a.app.navigationBars.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", addLabel)).firstMatch
            if plus.exists {
                plus.tap(); a.settle(1.2)
                _ = a.readAndDismissAlert(context: "\(row)-add")
                a.shot("\(row)-add")
                a.audit(screen: "\(row) add", nodes: a.nodes())
                a.back()
            }
            a.back()
        }

        // Bill reminders and the notification permission prompt.
        let monitor = a.monitorSystemAlerts(allow: false)
        let reminders = a.app.switches["Bill Reminders"].firstMatch
        if a.find(reminders) != nil {
            // Clear of the tab bar, or the tap opens the row that slides in under it.
            if reminders.frame.maxY > a.app.windows.firstMatch.frame.height - 140 { a.swipeUpGently() }
            reminders.tap(); a.settle(2)
            a.app.navigationBars.firstMatch.tap() // lets the interruption monitor run; the middle of the screen would open a row
            a.settle(1)
            a.shot("bill-reminders-denied")
            a.log(.info, "Bill Reminders after refusing notifications: value=\((reminders.value as? String) ?? "?").")
            _ = a.readAndDismissAlert(context: "reminders")
        }
        removeUIInterruptionMonitor(monitor)
    }

    // MARK: 5. Capture paths a simulator can reach

    @MainActor func test05_CapturePaths() throws {
        let a = Auditor(test: self, prefix: "j5", arguments: [])
        defer { a.attachLog() }
        a.launch()
        let monitor = a.monitorSystemAlerts(allow: false)
        defer { removeUIInterruptionMonitor(monitor) }

        if a.openTab("Import") {
            a.shot("import")
            if a.tapLabel("Choose Files", required: false) {
                a.settle(2)
                a.shot("document-picker")
                a.log(.info, "Choose Files opened: \(a.signature().key).")
                a.back()
            }
        }
        for action in ["Import Payment Screenshot", "Speak or Type an Entry", "Import Receipt"] {
            guard a.openTab("Home") else { break }
            if a.tapLabel(action, required: false) {
                a.settle(2)
                a.app.tap()
                a.settle(1)
                a.shot(action)
                a.audit(screen: action, nodes: a.nodes())
                if let s = a.readAndDismissAlert(context: action) { a.log(.info, "\(action) shows: \(s)") }
                // Tally Voice can take typed text.
                if action.hasPrefix("Speak") {
                    let field = a.app.textFields.firstMatch.exists ? a.app.textFields.firstMatch : a.app.textViews.firstMatch
                    if field.exists {
                        field.tap(); field.typeText("Coffee 4.75 yesterday"); a.settle(1)
                        a.shot("voice-typed")
                        a.audit(screen: "Voice typed", nodes: a.nodes())
                    } else { a.log(.note, "Speak: no text field to type into after refusing the microphone.") }
                }
                a.back(); a.back()
                a.confirmDiscard()
            }
        }
        // The Inbox and Today card links on Home.
        if a.openTab("Home") {
            for label in ["Financial Inbox", "How Your Daily Tally and Tally Rings work"] where a.tapLabel(label, required: false) {
                a.shot(label)
                a.audit(screen: label, nodes: a.nodes())
                a.back()
            }
        }
    }

    // MARK: 6. Lifecycle: relaunch, background, rotation

    @MainActor func test06_LifecycleAndPersistence() throws {
        let a = Auditor(test: self, prefix: "j6", arguments: [])
        defer { a.attachLog() }
        a.launch()
        guard a.openTab("Transactions") else { return }
        let before = a.app.cells.count
        a.shot("before-relaunch")
        a.app.terminate()
        a.launch()
        _ = a.openTab("Transactions")
        let after = a.app.cells.count
        a.log(before == after ? .pass : .issue, "Transactions after relaunch: \(before) rows before, \(after) after.")

        _ = a.openTab("Reports")
        XCUIDevice.shared.press(.home)
        a.settle(2)
        a.app.activate()
        a.settle(2)
        let onReports = a.app.navigationBars["Reports"].exists
        a.log(onReports ? .pass : .note, "Back from the background on Reports: \(onReports).")
        a.shot("after-background")

        XCUIDevice.shared.orientation = .landscapeLeft
        a.settle(2)
        a.shot("landscape")
        let frame = a.app.windows.firstMatch.frame
        a.log(.info, "Window after rotating to landscape: \(Int(frame.width))x\(Int(frame.height)) (portrait-only app).")
        XCUIDevice.shared.orientation = .portrait
        a.settle(1)
        a.checkAlive(after: "rotation")
    }

    // MARK: 7. Backup password rules and Delete All Data

    @MainActor func test07_BackupAndDeleteAll() throws {
        let a = Auditor(test: self, prefix: "j7", arguments: [])
        defer { a.attachLog() }
        a.launch()
        guard a.openTab("Settings"), a.tapLabel("Backup & Data") else { return }
        a.shot("backup-and-data")
        a.audit(screen: "Backup & Data", nodes: a.nodes())
        if a.tapLabel("Export Encrypted Backup") {
            a.shot("backup-password")
            a.audit(screen: "Backup password", nodes: a.nodes())
            let pw = a.app.secureTextFields["Password"].firstMatch
            let confirm = a.app.secureTextFields["Confirm password"].firstMatch
            let go: XCUIElement? = a.app.navigationBars["Encrypt Backup"].buttons["Export"]
            for (p, c, label) in [("a", "a", "one character"), ("Correct-Horse-42!", "Correct-Horse-43!", "mismatch"),
                                  ("Correct-Horse-42!", "Correct-Horse-42!", "valid")] where pw.exists {
                a.replaceText(in: pw, with: p)
                a.replaceText(in: confirm, with: c)
                let enabled = go?.isEnabled ?? false
                a.log(.info, "Backup password (\(label)): '\(go?.label ?? "?")' enabled=\(enabled).")
                a.shot("backup-\(label)")
                if label == "valid", enabled, let go {
                    go.tap(); a.settle(4)
                    a.shot("backup-export-ui")
                    a.log(.info, "After a valid backup password: screen \(a.signature().key).")
                    if let s = a.readAndDismissAlert(context: "backup") { a.log(.info, "Backup shows: \(s)") }
                    for name in ["Save", "Move", "Cancel"] where a.app.buttons[name].exists {
                        a.app.buttons[name].firstMatch.tap(); a.settle(3)
                        a.log(.info, "Tapped \(name) in the export screen.")
                        break
                    }
                    if let s = a.readAndDismissAlert(context: "backup-done") { a.log(.info, "After export: \(s)") }
                    a.shot("backup-after")
                    // The "Backup saved" note can arrive after the share sheet closes: read it too.
                    a.settle(2)
                    if let s = a.readAndDismissAlert(context: "backup-saved") { a.log(.info, "Then: \(s)") }
                }
            }
            if pw.exists { a.back() }
        }

        if a.tapLabel("Delete All Data") {
            a.shot("delete-all")
            a.audit(screen: "Delete All Data", nodes: a.nodes())
            let field = a.app.textFields["DELETE"].firstMatch
            let button: XCUIElement? = a.app.navigationBars["Delete All Data"].exists
                ? a.app.buttons.matching(NSPredicate(format: "label == 'Delete All Data'")).allElementsBoundByIndex.first(where: { $0.isHittable })
                : nil
            if field.exists, let button {
                a.replaceText(in: field, with: "delete")
                a.log(button.isEnabled ? .issue : .pass, "Delete All Data with lowercase 'delete': enabled=\(button.isEnabled).")
                a.replaceText(in: field, with: "DELETE ")
                a.log(.info, "Delete All Data with a trailing space 'DELETE ': enabled=\(button.isEnabled).")
                a.replaceText(in: field, with: "DELETE")
                a.dismissKeyboard()
                a.log(button.isEnabled ? .pass : .issue, "Delete All Data with 'DELETE': enabled=\(button.isEnabled).")
                if button.isEnabled {
                    button.tap(); a.settle(3)
                    a.shot("delete-all-confirm")
                    for name in ["Delete All Data", "Delete Everything", "Delete"] {
                        let c = a.app.buttons.matching(NSPredicate(format: "label == %@", name)).allElementsBoundByIndex.last
                        if let c, c.exists, c.isHittable { c.tap(); a.settle(3); break }
                    }
                    a.checkAlive(after: "Delete All Data")
                    a.shot("after-delete-all")
                    let welcome = a.app.staticTexts["Welcome to TallySeam"].exists
                    a.log(.info, "After Delete All Data: welcome guide shown=\(welcome), screen \(a.signature().key).")
                    if a.app.tabBars.firstMatch.exists, a.openTab("Transactions") {
                        a.log(a.app.cells.count == 0 ? .pass : .issue, "Transactions after Delete All Data: \(a.app.cells.count) rows.")
                        a.shot("transactions-after-delete-all")
                    }
                }
            } else { a.log(.issue, "Delete All Data screen has no DELETE field or button.") }
        }
    }
}
