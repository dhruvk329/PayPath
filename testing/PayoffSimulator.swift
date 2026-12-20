import Foundation

// MARK: - Payoff Simulator
//
// Deterministic, month-by-month simulation of paying off several loans at once.
// All numbers shown to the user come from here. The AI layer (AIStrategyService)
// only explains and personalizes these results; it never does the math itself.

enum PayoffMethod: String, CaseIterable, Codable, Identifiable {
    case avalanche   // extra money goes to the highest interest rate first
    case snowball    // extra money goes to the smallest balance first
    case minimumOnly // no extra payment, just the scheduled EMIs

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .avalanche: return "Avalanche"
        case .snowball: return "Snowball"
        case .minimumOnly: return "Minimum payments"
        }
    }

    var shortDescription: String {
        switch self {
        case .avalanche: return "Highest interest rate first. Saves the most interest."
        case .snowball: return "Smallest balance first. Clears loans fastest for motivation."
        case .minimumOnly: return "Only the scheduled EMIs, no extra payment."
        }
    }
}

/// A simplified view of a loan used by the simulator.
struct SimLoan: Identifiable, Equatable {
    let id: UUID
    let name: String
    let balance: Double        // outstanding principal
    let annualRate: Double     // e.g. 12.5 means 12.5% per year
    let monthlyPayment: Double // scheduled EMI

    init(id: UUID = UUID(), name: String, balance: Double, annualRate: Double, monthlyPayment: Double) {
        self.id = id
        self.name = name
        self.balance = max(0, balance)
        self.annualRate = max(0, annualRate)
        self.monthlyPayment = max(0, monthlyPayment)
    }

    init(from loan: LoanData) {
        self.init(id: loan.id,
                  name: loan.name,
                  balance: loan.remainingAmount,
                  annualRate: loan.interestRate,
                  monthlyPayment: loan.monthlyPayment)
    }

    var monthlyInterest: Double { balance * annualRate / 12.0 / 100.0 }

    /// True when the EMI does not even cover the monthly interest, so the loan never shrinks on its own.
    var isUnderwater: Bool { balance > 0 && monthlyPayment <= monthlyInterest }
}

struct LoanPayoffEvent: Identifiable, Equatable {
    let id: UUID
    let name: String
    let month: Int // months from today
}

struct PayoffResult: Identifiable {
    let method: PayoffMethod
    let extraMonthly: Double
    let months: Int?                 // nil if not paid off within the simulation limit
    let totalInterest: Double
    let totalPaid: Double
    let payoffOrder: [LoanPayoffEvent]
    let balanceByMonth: [Double]     // total balance at the start of each month, index 0 = today

    var id: String { method.rawValue }
    var isPaidOff: Bool { months != nil }

    func debtFreeDate(from start: Date = Date()) -> Date? {
        guard let months else { return nil }
        return Calendar.current.date(byAdding: .month, value: months, to: start)
    }
}

enum PayoffSimulator {
    static let maxMonths = 600 // 50 years
    private static let epsilon = 0.005

    /// Simulates paying off all loans with a given extra monthly budget and method.
    ///
    /// Each month: interest accrues on every loan, every loan gets its scheduled EMI,
    /// and the extra budget plus any EMIs freed up by loans already paid off ("rollover")
    /// goes to the target loan chosen by the method.
    static func simulate(loans: [SimLoan], extraMonthly: Double, method: PayoffMethod) -> PayoffResult {
        let extra = method == .minimumOnly ? 0 : max(0, extraMonthly)
        var balances = loans.map { $0.balance }
        let rates = loans.map { $0.annualRate / 12.0 / 100.0 }
        let emis = loans.map { $0.monthlyPayment }
        // The total monthly budget stays constant: EMIs + extra. Freed-up EMIs roll over.
        let budget = emis.reduce(0, +) + extra

        var totalInterest = 0.0
        var totalPaid = 0.0
        var payoffOrder: [LoanPayoffEvent] = []
        var history: [Double] = [balances.reduce(0, +)]

        // Loans that are already at zero count as paid off at month 0.
        for (i, loan) in loans.enumerated() where balances[i] <= epsilon {
            payoffOrder.append(LoanPayoffEvent(id: loan.id, name: loan.name, month: 0))
        }

        var month = 0
        while balances.contains(where: { $0 > epsilon }) && month < maxMonths {
            month += 1

            // 1. Interest accrues.
            for i in balances.indices where balances[i] > epsilon {
                let interest = balances[i] * rates[i]
                balances[i] += interest
                totalInterest += interest
            }

            // 2. Scheduled EMIs on every open loan.
            var remainingBudget = budget
            for i in balances.indices where balances[i] > epsilon {
                let pay = min(emis[i], balances[i], remainingBudget)
                balances[i] -= pay
                remainingBudget -= pay
                totalPaid += pay
            }

            // 3. Extra money plus rollover goes to targets in method order.
            if method != .minimumOnly {
                for i in targetOrder(balances: balances, loans: loans, method: method) {
                    guard remainingBudget > epsilon else { break }
                    guard balances[i] > epsilon else { continue }
                    let pay = min(remainingBudget, balances[i])
                    balances[i] -= pay
                    remainingBudget -= pay
                    totalPaid += pay
                }
            }

            // 4. Record loans that just reached zero.
            for (i, loan) in loans.enumerated() where balances[i] <= epsilon {
                balances[i] = 0
                if !payoffOrder.contains(where: { $0.id == loan.id }) {
                    payoffOrder.append(LoanPayoffEvent(id: loan.id, name: loan.name, month: month))
                }
            }

            history.append(balances.reduce(0, +))
        }

        let paidOff = !balances.contains(where: { $0 > epsilon })
        return PayoffResult(method: method,
                            extraMonthly: extra,
                            months: paidOff ? month : nil,
                            totalInterest: totalInterest,
                            totalPaid: totalPaid,
                            payoffOrder: payoffOrder,
                            balanceByMonth: history)
    }

    /// Runs all three methods so they can be compared side by side.
    static func compare(loans: [SimLoan], extraMonthly: Double) -> [PayoffResult] {
        PayoffMethod.allCases.map { simulate(loans: loans, extraMonthly: extraMonthly, method: $0) }
    }

    /// Smallest extra monthly payment needed to be debt-free within `targetMonths`,
    /// found with a binary search. Returns 0 if the scheduled EMIs already meet the target,
    /// and nil if the target cannot be reached even with a very large extra payment.
    static func requiredExtra(loans: [SimLoan], targetMonths: Int, method: PayoffMethod = .avalanche) -> Double? {
        guard targetMonths > 0, !loans.isEmpty else { return nil }
        let effectiveMethod: PayoffMethod = method == .minimumOnly ? .avalanche : method

        func meetsTarget(_ extra: Double) -> Bool {
            guard let months = simulate(loans: loans, extraMonthly: extra, method: effectiveMethod).months else { return false }
            return months <= targetMonths
        }

        if meetsTarget(0) { return 0 }

        // Upper bound: paying off the full balance plus interest in the target window always works.
        let totalBalance = loans.reduce(0) { $0 + $1.balance }
        var high = max(1, totalBalance * 2)
        guard meetsTarget(high) else { return nil }

        var low = 0.0
        for _ in 0..<40 {
            let mid = (low + high) / 2
            if meetsTarget(mid) { high = mid } else { low = mid }
        }
        return (high * 100).rounded(.up) / 100
    }

    private static func targetOrder(balances: [Double], loans: [SimLoan], method: PayoffMethod) -> [Int] {
        let open = balances.indices.filter { balances[$0] > epsilon }
        switch method {
        case .avalanche:
            return open.sorted {
                loans[$0].annualRate != loans[$1].annualRate
                    ? loans[$0].annualRate > loans[$1].annualRate
                    : balances[$0] < balances[$1]
            }
        case .snowball:
            return open.sorted {
                balances[$0] != balances[$1]
                    ? balances[$0] < balances[$1]
                    : loans[$0].annualRate > loans[$1].annualRate
            }
        case .minimumOnly:
            return []
        }
    }
}
