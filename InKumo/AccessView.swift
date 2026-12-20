import StoreKit
import SwiftUI

struct AccessView: View {
    @Environment(\.scenePhase) private var phase
    @State private var router = RouterStore()
    @StateObject private var store = PurchaseStore()

    var body: some View {
        ZStack {
            InTheme.background.ignoresSafeArea()
            if store.status.hasAccess {
                ContentView(router: router)
            } else if store.status == .checking {
                ProgressView("Checking purchases…")
            } else {
                UnlockView()
            }
        }
        .environmentObject(store)
        .preferredColorScheme(.dark)
        .tint(InTheme.green)
        .task { await store.observe() }
        .task { await store.start() }
        .task(id: store.status) { await store.monitorExpiry() }
        .task(id: store.status == .unlocked) {
            if store.status != .unlocked { await store.loadProducts() }
        }
        .onChange(of: store.status.hasAccess) { wasAllowed, allowed in
            guard wasAllowed && !allowed else { return }
            UIApplication.shared.isIdleTimerDisabled = false
            router.endSession()
            router = RouterStore()
        }
        .onChange(of: phase) { _, next in
            guard next == .active else { return }
            store.checkDeadline()
            Task {
                await store.refresh()
                if store.options.needsRetry && !store.loadingPrices && !store.busy {
                    await store.loadProducts()
                }
            }
        }
    }
}

private struct UnlockView: View {
    @EnvironmentObject private var store: PurchaseStore

    private var heading: String {
        switch store.status {
        case .expired: return "Your 14-Day Trial Has Ended"
        case .unverified: return "Verify Your Purchase"
        default: return "14 Days of Full Access"
        }
    }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 24) {
                    BrandLogo().scaleEffect(1.35).padding(.vertical, 12)
                    VStack(spacing: 10) {
                        Text(heading).font(.system(.title2, design: .rounded).weight(.semibold))
                            .foregroundStyle(.primary).accessibilityAddTraits(.isHeader)
                        switch store.status {
                        case .expired:
                            Text("Purchase In.Kumo once to continue routing, editing channels and using Salvos. Your router settings are unchanged.")
                        case .unverified:
                            Text("Restore your purchases to check your access with Apple.")
                        default:
                            Text("Try all In.Kumo features free for 14 days. When the trial ends, routing, channel editing and Salvos require a one-off purchase.")
                        }
                        Text("No subscription. No automatic charge.")
                            .fontWeight(.medium).foregroundStyle(InTheme.yellow)
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    PurchaseControls()
                }
                .multilineTextAlignment(.center)
                .padding(24)
                .frame(maxWidth: 450)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
        }
    }
}

private struct PurchaseControls: View {
    @EnvironmentObject private var store: PurchaseStore

    var body: some View {
        VStack(spacing: 8) {
            if AppStore.canMakePayments {
                if store.status == .ready {
                    Button { Task { await store.purchase(trial: true) } } label: {
                        Text("Start Free Trial")
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .foregroundStyle(.black)
                            .background(InTheme.accent, in: Capsule())
                    }
                    .disabled(!store.options.canStart || store.loadingPrices)
                    .opacity(store.options.canStart ? 1 : 0.55)
                }
                Button { Task { await store.purchase(trial: false) } } label: {
                    Text(store.fullProduct.map { "Purchase App · \($0.displayPrice)" } ?? "Purchase App")
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(.white.opacity(0.09), in: Capsule())
                }
                .disabled(!store.options.canPurchase || store.loadingPrices)
                .opacity(store.options.canPurchase ? 1 : 0.6)
                if let full = store.fullProduct {
                    Text("Full access costs \(full.displayPrice) once.").foregroundStyle(.secondary)
                }
            } else {
                Text("Purchases are disabled on this device. You can still restore an existing purchase.")
            }
            Button("Restore Purchases") { Task { await store.restore() } }
                .foregroundStyle(InTheme.green).frame(minHeight: 44)
            if store.loadingPrices || store.busy {
                ProgressView()
            } else if store.options.needsRetry {
                if store.fullProduct == nil {
                    Text("The App Store price is unavailable. Check your internet connection and retry.")
                } else if store.status == .ready && store.trialProduct == nil {
                    Text("The free trial is unavailable from the App Store. Please retry.")
                }
                Button("Retry App Store") { Task { await store.retry() } }
                    .foregroundStyle(InTheme.green).frame(minHeight: 44)
            }
            if let message = store.message {
                Text(message).foregroundStyle(InTheme.yellow).accessibilityAddTraits(.updatesFrequently)
            }
        }
        .font(.footnote)
        .buttonStyle(.plain)
        .disabled(store.busy)
    }
}

struct AccessSection: View {
    @EnvironmentObject private var store: PurchaseStore

    var body: some View {
        Section {
            if let end = store.status.trialEnd {
                LabeledContent("Trial ends") {
                    Text(end.formatted(date: .abbreviated, time: .shortened))
                }
                PurchaseControls().multilineTextAlignment(.center)
            } else if store.status == .unlocked {
                Label("Full access", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(InTheme.green)
            }
        } header: {
            Text("In.Kumo access").font(.caption2.weight(.medium))
        }
    }
}
