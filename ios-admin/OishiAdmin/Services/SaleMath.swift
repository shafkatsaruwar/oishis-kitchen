import Foundation

/// The register's money rules, kept free of UI and network code so they can be
/// compiled and checked on their own.
///
/// Everything works in whole cents. A Double cannot hold 15.99 exactly, and
/// comparing `15.99 + 0.01` with `16.00` is how change ends up a cent out.
enum SaleMath {

    /// Dollars to whole cents, rounded — the only safe form to compare money in.
    static func cents(_ dollars: Double) -> Int {
        Int((dollars * 100).rounded())
    }

    /// "$4.01", straight from cents so no float formatting can nudge it.
    static func money(_ cents: Int) -> String {
        let sign = cents < 0 ? "-" : ""
        let magnitude = abs(cents)
        return "\(sign)$\(magnitude / 100).\(String(format: "%02d", magnitude % 100))"
    }

    /// What goes back to the customer. Never negative: paying less than the
    /// total is "short by", which the odd-amount screen reports, not change.
    static func changeCents(tenderedCents: Int, totalCents: Int) -> Int {
        max(0, tenderedCents - totalCents)
    }

    /// What to count out for an amount of change: whole dollars, then quarters,
    /// dimes, nickels and pennies, using the fewest pieces. Taking the biggest
    /// coin first is optimal for US coins.
    struct ChangeBreakdown: Equatable {
        var dollars = 0
        var quarters = 0
        var dimes = 0
        var nickels = 0
        var pennies = 0

        var totalCents: Int { dollars * 100 + quarters * 25 + dimes * 10 + nickels * 5 + pennies }

        /// "14 dollars · 1 quarter · 1 penny" — only what is actually handed over.
        var spoken: String {
            func part(_ n: Int, _ one: String, _ many: String) -> String? {
                n == 0 ? nil : "\(n) \(n == 1 ? one : many)"
            }
            return [
                part(dollars, "dollar", "dollars"),
                part(quarters, "quarter", "quarters"),
                part(dimes, "dime", "dimes"),
                part(nickels, "nickel", "nickels"),
                part(pennies, "penny", "pennies"),
            ]
            .compactMap { $0 }
            .joined(separator: " · ")
        }
    }

    static func changeBreakdown(cents: Int) -> ChangeBreakdown {
        var left = max(0, cents)
        var out = ChangeBreakdown()
        out.dollars = left / 100;  left %= 100
        out.quarters = left / 25;  left %= 25
        out.dimes = left / 10;     left %= 10
        out.nickels = left / 5;    left %= 5
        out.pennies = left
        return out
    }

    /// The bills a customer is likely to hand over, after the exact amount: the
    /// next $1, $5, $10 and $20 up from the total, then $50 and $100. Only
    /// amounts above the total survive, repeats are dropped, and at most `limit`
    /// are kept. Whole dollars.
    ///
    ///     $15.99 -> 16, 20, 50, 100
    ///     $13.50 -> 14, 15, 20, 50
    ///     $20.00 -> 50, 100          (20 is the exact amount, not a bill above it)
    ///
    /// Identical to the website register's `quickBills`, so the two screens
    /// offer the same buttons for the same total.
    static func quickBills(totalCents: Int, limit: Int = 4) -> [Int] {
        guard totalCents > 0 else { return [] }

        func roundedUp(toMultipleOf dollars: Int) -> Int {
            let step = dollars * 100
            return ((totalCents + step - 1) / step) * dollars
        }

        var bills: [Int] = []
        let candidates = [
            roundedUp(toMultipleOf: 1),
            roundedUp(toMultipleOf: 5),
            roundedUp(toMultipleOf: 10),
            roundedUp(toMultipleOf: 20),
            50,
            100,
        ]
        for candidate in candidates {
            guard candidate * 100 > totalCents, !bills.contains(candidate) else { continue }
            bills.append(candidate)
            if bills.count == limit { break }
        }
        return bills
    }
}

/// What a failed attempt to send a sale means for the register.
enum SaleSendFailure: Equatable {
    /// It never reached the server, was too slow, or the server was struggling
    /// (5xx, 408, 429, a database that is restarting). The sale stays on the
    /// device and is retried — nothing is wrong with the sale itself.
    case offline

    /// The server refused the login, not the sale: 401/403, row-level security
    /// on a signed-out session, an expired or invalid token. The sale stays and
    /// waits for a sign-in. Calling this "rejected" would tell the vendor to
    /// write down a sale that is perfectly good.
    case needsSignIn

    /// That order number is already there: an earlier attempt landed even
    /// though we never heard back. Counts as saved.
    case duplicate

    /// The server read the sale and said no — a constraint, a missing column,
    /// bad data. Retrying will not help, so the vendor is told to write it down.
    case rejected(String)
}

enum SaleErrorClassifier {

    /// Takes the few facts that matter, pulled out of whatever error was thrown,
    /// so the rules can be checked without the network libraries.
    ///
    /// - Parameters:
    ///   - urlErrorCode: an `NSURLErrorDomain` code, when the request never got an answer.
    ///   - httpStatus: the HTTP status, when the server's reply was not PostgREST's own JSON.
    ///   - postgrestCode: the SQLSTATE or `PGRST…` code from a PostgREST error body.
    ///   - message: the server's words, with its detail and hint appended.
    static func classify(
        urlErrorCode: Int?,
        httpStatus: Int?,
        postgrestCode: String?,
        message: String
    ) -> SaleSendFailure {
        let code = postgrestCode ?? ""
        let words = message.lowercased()

        // A unique violation on the order number means the sale is already
        // there. On any other column it is a genuine rejection, below.
        if code == "23505", words.contains("order_number") { return .duplicate }

        // No answer at all: no signal, a timeout, a dropped connection, or our
        // own cancellation. The outcome is unknown, so the sale is kept and
        // checked for before it is ever sent again.
        if urlErrorCode != nil { return .offline }

        if ["42501", "PGRST301", "PGRST302", "PGRST303"].contains(code)
            || httpStatus == 401 || httpStatus == 403
            || words.contains("jwt") {
            return .needsSignIn
        }

        let transientCodes: Set<String> = [
            "40001", "40P01",                               // serialization failure, deadlock
            "PGRST000", "PGRST001", "PGRST002", "PGRST003", // database unreachable, schema cache loading, pool timeout
        ]
        if transientCodes.contains(code)
            || code.hasPrefix("08")      // connection exception
            || code.hasPrefix("53")      // out of resources (too many connections)
            || code.hasPrefix("57")      // operator intervention (restart, shutdown)
            || httpStatus == 408 || httpStatus == 425 || httpStatus == 429
            || (httpStatus.map { (500...599).contains($0) } ?? false) {
            return .offline
        }

        return .rejected(message.isEmpty ? "The server refused this sale." : message)
    }
}
