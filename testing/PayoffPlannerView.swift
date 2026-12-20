import SwiftUI
import Charts

/// Multi-loan payoff planner: compares avalanche, snowball, and minimum payments,
/// solves for the extra payment needed to hit a target date, and generates an
/// AI payoff plan with Gemini (with a rule-based fallback).
struct PayoffPlannerView: View {
    var focusLoanID: UUID? = nil

    @EnvironmentObject var userDataManager: UserDataManager
    @Environment(\.dismiss) private var dismiss

    @State private var extraMonthly: Double = 0
    @State private var hasTarget = false
    @State private var targetDate: Date = Calendar.current.date(byAdding: .year, value: 2, to: Date()) ?? Date()
    @State private var plan: AIPayoffPlan?
    @State private var isGenerating = false

    // MARK: Derived data

    private var simLoans: [SimLoan] {
        userDataManager.loans
            .filter { $0.remainingAmount > 0 }
            .map(SimLoan.init(from:))
    }

    private var results: [PayoffResult] {
        PayoffSimulator.compare(loans: simLoans, extraMonthly: extraMonthly)
    }

    private var targetMonths: Int? {
        guard hasTarget else { return nil }
        let months = Calendar.current.dateComponents([.month], from: Date(), to: targetDate).month ?? 0
        return max(1, months)
    }

    private var requiredExtra: Double? {
        guard let targetMonths else { return nil }
        return PayoffSimulator.requiredExtra(loans: simLoans, targetMonths: targetMonths)
    }

    private var sliderMax: Double {
        let totalEMI = simLoans.reduce(0) { $0 + $1.monthlyPayment }
        let base = max(totalEMI * 2, 1000)
        return (base / 100).rounded(.up) * 100
    }

    private var recommendedMethod: PayoffMethod {
        plan?.recommendedMethod ?? .avalanche
    }

    private func result(_ method: PayoffMethod) -> PayoffResult? {
        results.first { $0.method == method }
    }

    private func fmt(_ amount: Double) -> String {
        userDataManager.formatCurrency(amount)
    }

    // MARK: Body

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 20) {
                    if simLoans.isEmpty {
                        emptyState
                    } else {
                        inputsCard
                        comparisonSection
                        if hasTarget { targetCard }
                        balanceChartCard
                        payoffOrderCard
                        aiPlanCard
                    }
                }
                .padding()
            }
            .navigationTitle("Payoff Planner")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .onChange(of: extraMonthly) { plan = nil }
            .onChange(of: hasTarget) { plan = nil }
            .onChange(of: targetDate) { plan = nil }
        }
    }

    // MARK: Sections

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 44))
                .foregroundColor(.green)
            Text("No open loans")
                .font(.title3).fontWeight(.semibold)
            Text("Add a loan to see your payoff plan.")
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(40)
        .background(cardBackground(.green))
    }

    private var inputsCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Your plan")
                .font(.title3).fontWeight(.semibold)

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Extra payment per month")
                        .foregroundColor(.secondary)
                    Spacer()
                    Text(fmt(extraMonthly))
                        .fontWeight(.semibold)
                        .monospacedDigit()
                }
                Slider(value: $extraMonthly, in: 0...sliderMax, step: max(1, (sliderMax / 100).rounded()))
                    .tint(.purple)
                Text("On top of your scheduled EMIs. When a loan is paid off, its EMI rolls into the next one.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Divider()

            Toggle("Set a target debt-free date", isOn: $hasTarget.animation())
                .tint(.purple)
            if hasTarget {
                DatePicker("Target date",
                           selection: $targetDate,
                           in: (Calendar.current.date(byAdding: .month, value: 1, to: Date()) ?? Date())...,
                           displayedComponents: .date)
            }
        }
        .padding(20)
        .background(cardBackground(.purple))
    }

    private var comparisonSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Compare strategies")
                .font(.title3).fontWeight(.semibold)
            ForEach(results) { result in
                strategyCard(result)
            }
        }
    }

    private func strategyCard(_ result: PayoffResult) -> some View {
        let isRecommended = result.method == recommendedMethod
        let minimumInterest = self.result(.minimumOnly)?.totalInterest ?? result.totalInterest
        let saved = max(0, minimumInterest - result.totalInterest)

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(result.method.displayName)
                    .font(.headline)
                if isRecommended && result.method != .minimumOnly {
                    Text(plan == nil ? "Default" : "Recommended")
                        .font(.caption).fontWeight(.semibold)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Color.purple.opacity(0.2))
                        .foregroundColor(.purple)
                        .clipShape(Capsule())
                }
                Spacer()
            }
            Text(result.method.shortDescription)
                .font(.caption)
                .foregroundColor(.secondary)

            HStack(alignment: .top) {
                stat(title: "Debt-free",
                     value: result.debtFreeDate().map { $0.formatted(.dateTime.month(.abbreviated).year()) } ?? "Never",
                     detail: result.months.map { "\($0) months" } ?? "EMI too low")
                Spacer()
                stat(title: "Total interest", value: fmt(result.totalInterest), detail: nil)
                Spacer()
                stat(title: "Saved", value: result.method == .minimumOnly ? "-" : fmt(saved), detail: nil)
            }
        }
        .padding(16)
        .background(cardBackground(isRecommended && result.method != .minimumOnly ? .purple : .gray))
    }

    private func stat(title: String, value: String, detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption)
                .foregroundColor(.secondary)
            Text(value)
                .font(.subheadline).fontWeight(.semibold)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if let detail {
                Text(detail)
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
        }
    }

    private var targetCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Target: \(targetDate.formatted(.dateTime.month(.wide).year()))", systemImage: "target")
                .font(.headline)
            if let required = requiredExtra {
                if required <= extraMonthly {
                    Text("You're on track. Your current extra payment meets this target.")
                        .foregroundColor(.green)
                } else {
                    Text("You need about \(fmt(required)) extra per month to be debt-free by then.")
                    Button("Use \(fmt(required)) per month") {
                        extraMonthly = min(sliderMax, required)
                    }
                    .font(.subheadline).fontWeight(.medium)
                    .disabled(required > sliderMax)
                }
            } else {
                Text("This date isn't reachable with a realistic extra payment. Try a later date.")
                    .foregroundColor(.orange)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(cardBackground(.blue))
    }

    private struct ChartPoint: Identifiable {
        let id = UUID()
        let month: Int
        let balance: Double
        let series: String
    }

    private var chartPoints: [ChartPoint] {
        let shown: [PayoffMethod] = [.minimumOnly, recommendedMethod == .snowball ? .snowball : .avalanche]
        var points: [ChartPoint] = []
        for method in shown {
            guard let simulated = result(method) else { continue }
            let history = simulated.balanceByMonth
            let stride = max(1, history.count / 120) // keep the chart light
            for index in Swift.stride(from: 0, to: history.count, by: stride) {
                points.append(ChartPoint(month: index, balance: history[index], series: method.displayName))
            }
            if let last = history.indices.last, last % stride != 0 {
                points.append(ChartPoint(month: last, balance: history[last], series: method.displayName))
            }
        }
        return points
    }

    private var balanceChartCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Total balance over time")
                .font(.title3).fontWeight(.semibold)
            Chart(chartPoints) { point in
                LineMark(
                    x: .value("Month", point.month),
                    y: .value("Balance", point.balance)
                )
                .foregroundStyle(by: .value("Strategy", point.series))
                .interpolationMethod(.monotone)
            }
            .chartXAxisLabel("Months from today")
            .frame(height: 220)
        }
        .padding(20)
        .background(cardBackground(.blue))
    }

    private var payoffOrderCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Payoff order (\(recommendedMethod.displayName.lowercased()))")
                .font(.title3).fontWeight(.semibold)
            if let order = result(recommendedMethod)?.payoffOrder, !order.isEmpty {
                ForEach(Array(order.enumerated()), id: \.element.id) { index, event in
                    HStack {
                        Text("\(index + 1)")
                            .font(.caption).fontWeight(.bold)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(Color.purple.opacity(0.2)))
                        Text(event.name)
                            .fontWeight(event.id == focusLoanID ? .semibold : .regular)
                        Spacer()
                        Text(payoffDateText(monthsFromNow: event.month))
                            .foregroundColor(.secondary)
                            .monospacedDigit()
                    }
                }
            } else {
                Text("At the current payments, these loans are not paid off within 50 years.")
                    .foregroundColor(.orange)
            }
        }
        .padding(20)
        .background(cardBackground(.purple))
    }

    private func payoffDateText(monthsFromNow months: Int) -> String {
        guard let date = Calendar.current.date(byAdding: .month, value: months, to: Date()) else { return "" }
        return date.formatted(.dateTime.month(.abbreviated).year())
    }

    // MARK: AI plan

    private var aiPlanCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "sparkles")
                    .font(.title2)
                    .foregroundColor(.purple)
                Text("AI payoff plan")
                    .font(.title3).fontWeight(.semibold)
                Spacer()
            }

            if isGenerating {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Gemini is reviewing your loans and the simulation...")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
                .padding(.vertical, 8)
            } else if let plan {
                planContent(plan)
                Button("Regenerate") { generatePlan() }
                    .font(.subheadline)
            } else {
                Text("Get a personalized plan based on your loans, your extra payment, and your target date.")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                Button {
                    generatePlan()
                } label: {
                    Label("Generate AI plan", systemImage: "sparkles")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color.purple)
                        .foregroundColor(.white)
                        .cornerRadius(12)
                }
            }
        }
        .padding(20)
        .background(cardBackground(.purple))
    }

    @ViewBuilder
    private func planContent(_ plan: AIPayoffPlan) -> some View {
        Text(plan.headline)
            .font(.headline)
            .fixedSize(horizontal: false, vertical: true)
        Text(plan.reasoning)
            .font(.body)
            .fixedSize(horizontal: false, vertical: true)

        sectionTitle("Next steps")
        ForEach(Array(plan.steps.enumerated()), id: \.offset) { index, step in
            HStack(alignment: .top, spacing: 8) {
                Text("\(index + 1).").fontWeight(.semibold)
                Text(step).fixedSize(horizontal: false, vertical: true)
            }
        }

        if !plan.loanInsights.isEmpty {
            sectionTitle("Loan by loan")
            ForEach(plan.loanInsights) { insight in
                VStack(alignment: .leading, spacing: 2) {
                    Text(insight.loanName).fontWeight(.semibold)
                    Text(insight.advice)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }

        if !plan.watchOuts.isEmpty {
            sectionTitle("Watch out for")
            ForEach(plan.watchOuts, id: \.self) { item in
                Label(item, systemImage: "exclamationmark.triangle")
                    .foregroundColor(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        Text(plan.source == .gemini
             ? "Generated by Gemini from your loan data. All amounts and dates come from PayPath's calculations. This is general guidance, not financial advice."
             : "Offline plan generated on device because the AI service was unavailable. This is general guidance, not financial advice.")
            .font(.caption2)
            .foregroundColor(.secondary)
            .padding(.top, 4)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.subheadline).fontWeight(.semibold)
            .foregroundColor(.purple)
            .padding(.top, 6)
    }

    private func generatePlan() {
        let context = PayoffContext(
            loans: userDataManager.loans.filter { $0.remainingAmount > 0 },
            extraMonthly: extraMonthly,
            targetDate: hasTarget ? targetDate : nil,
            focusLoanID: focusLoanID,
            results: results,
            requiredExtraForTarget: requiredExtra,
            formatCurrency: { userDataManager.formatCurrency($0) }
        )
        isGenerating = true
        Task {
            let newPlan = await AIStrategyService.shared.generatePlan(for: context)
            withAnimation {
                plan = newPlan
                isGenerating = false
            }
        }
    }

    // MARK: Styling

    private func cardBackground(_ color: Color) -> some View {
        RoundedRectangle(cornerRadius: 18)
            .fill(.ultraThinMaterial)
            .overlay(
                RoundedRectangle(cornerRadius: 18)
                    .stroke(color.opacity(0.3), lineWidth: 1)
            )
    }
}
