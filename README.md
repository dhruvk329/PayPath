# PayPath

PayPath is an iOS app that helps people track and pay off their loans. You add each loan with its balance, interest rate, and dates, and the app shows your progress, calculates EMIs and amortization, simulates different payoff strategies across all your loans, and uses Gemini to turn the results into a personalized payoff plan.

Built as a team project in Swift and SwiftUI with a Firebase backend. Currently in App Store review.

<p>
  <img src="screenshots/01-welcome.jpg" width="200" alt="Welcome screen">
  <img src="screenshots/02-dashboard.jpg" width="200" alt="Dashboard with loan totals">
  <img src="screenshots/03-your-loans.jpg" width="200" alt="Debt payoff progress chart and loan list">
</p>
<p>
  <img src="screenshots/04-loan-details.jpg" width="200" alt="Loan details with payment breakdown">
  <img src="screenshots/05-emi-calculator.jpg" width="200" alt="EMI calculator with principal and interest breakdown">
  <img src="screenshots/06-profile.jpg" width="200" alt="Profile and settings">
</p>

## Features

- **Loan tracking:** add, edit, and track multiple loans (personal, car, student, mortgage, credit card and more) with progress for each one
- **Debt payoff chart:** a projected payoff curve built with Swift Charts, including an estimated debt-free date
- **EMI calculator:** monthly payment, total interest, and a principal vs. interest breakdown, plus "what if" scenarios such as increasing the EMI
- **AI payoff planner:** compares avalanche, snowball, and minimum payments across all loans, finds the extra monthly payment needed to hit a target debt-free date, and generates a personalized plan with Gemini (see below)
- **PDF reports:** generates a full loan report with PDFKit that you can save and share
- **Secure sign-in:** Firebase Authentication with Face ID / Touch ID, and user data stored in Firestore
- **Reminders and settings:** payment reminders, multi-currency support, and privacy and security settings

## How the AI payoff planner works

The planner separates the math from the language model, so the AI never makes up numbers.

1. **Simulation (`PayoffSimulator.swift`).** A deterministic month-by-month simulation runs across all of the user's loans. Each month interest accrues, every EMI is paid, and the extra monthly budget plus EMIs freed up by paid-off loans roll into the next target loan. It compares three methods:
   - **Avalanche:** highest interest rate first, which minimizes total interest
   - **Snowball:** smallest balance first, which clears loans sooner
   - **Minimum payments:** scheduled EMIs only, as the baseline

   For each method it returns months to debt-free, total interest, payoff order, and the balance curve for the chart. It also flags loans whose EMI does not cover the monthly interest.
2. **Target timeline.** If the user sets a target debt-free date, a binary search over the simulator finds the smallest extra monthly payment that meets it.
3. **Gemini plan (`AIStrategyService.swift`).** The loans and simulation results are sent to Gemini through **Firebase AI Logic**, with a JSON response schema. Gemini recommends avalanche or snowball for this user, explains the trade-off, and writes next steps, per-loan advice, and risks. The prompt tells it to use only the numbers provided, and every amount and date in the UI comes from the simulator.
4. **Guardrails and fallback.** The response is validated (allowed method, step count, known loan names). If the call fails, the device is offline, or the answer is invalid, the app falls back to a rule-based plan built from the same simulation, and the UI labels which one the user is seeing. Results are cached so the same inputs don't trigger repeat calls.

EMIs use the standard amortization formula: `EMI = P × r × (1 + r)^n / ((1 + r)^n − 1)`, where `r` is the monthly interest rate and `n` is the number of months.

## Built with

- Swift and SwiftUI (Xcode)
- Swift Charts and PDFKit
- Firebase AI Logic (Gemini) for the payoff plan
- Firebase Authentication and Cloud Firestore
- LocalAuthentication (Face ID / Touch ID)

## Project structure

The main app code lives in the `testing/` folder (the Xcode project's original name):

- `PayoffSimulator.swift`: multi-loan payoff simulation and target-date solver
- `AIStrategyService.swift`: Gemini prompt, response schema, validation, and rule-based fallback
- `PayoffPlannerView.swift`: the planner screen with strategy comparison, chart, and AI plan
- `LoanTrackerDashboard.swift`, `LoansListView.swift`, `LoanDetailView.swift`: dashboard, loan list, and loan details
- `EMICalculatorView.swift`: EMI calculator and what-if scenarios
- `DebtProgressChartView.swift`: payoff chart
- `LoanReportGenerator.swift`: PDF report generation
- `AuthViewModel.swift`, `FirebaseManager.swift`, `BiometricAuthManager.swift`: authentication and data storage
- `UserDataManager.swift`, `CurrencyManager.swift`: user data and currency formatting

## Running it locally

1. Open `testing.xcodeproj` in Xcode.
2. Create your own Firebase project, download its `GoogleService-Info.plist`, and add it to the project. It is not included in this repo.
3. In the Firebase console, open **AI Logic** and enable the **Gemini Developer API**.
4. Build and run on an iOS simulator or device.

## Feedback

Six finance professionals reviewed the app during development and found the payoff strategies practical for everyday users.

## Team

PayPath was built by a team of three. I led the app's design and architecture, wrote a large part of the SwiftUI code, and worked on the Firebase integration.
