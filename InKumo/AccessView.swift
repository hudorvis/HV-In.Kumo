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
        .task(id: store.status == .checking) { await store.monitorLaunch() }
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
            guard !store.busy else { return }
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
        default: return "Try In.Kumo free for 14 days"
        }
    }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 24) {
                    VStack(spacing: 7) {
                        HStack(spacing: 0) {
                            Text("In").fontWeight(.medium)
                            Text(".").fontWeight(.bold).foregroundStyle(InTheme.yellow)
                            Text("Kumo").fontWeight(.light)
                        }
                        .font(.system(.largeTitle, design: .rounded))
                        Capsule().fill(InTheme.accent).frame(width: 56, height: 2)
                    }
                    .accessibilityElement(children: .ignore).accessibilityLabel("In.Kumo")
                    .padding(.vertical, 8)
                    VStack(spacing: 10) {
                        Text(heading).font(.system(.title2, design: .rounded).weight(.semibold))
                            .foregroundStyle(.primary).accessibilityAddTraits(.isHeader)
                        switch store.status {
                        case .expired:
                            Text("Purchase In.Kumo once to continue routing, editing channels and using Salvos. Your router settings are unchanged.")
                        case .unverified:
                            Text("Restore your purchases to check your access with Apple.")
                        default:
                            Text("Control your router, edit channels and use Salvos free for 14 days. Purchase once to keep using In.Kumo after the trial.")
                        }
                        Text("No subscription. No automatic charge.")
                            .fontWeight(.medium).foregroundStyle(InTheme.yellow)
                    }
                    .font(.subheadline)
                    .foregroundStyle(.primary)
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

    private var offersTrial: Bool { store.status == .ready }

    var body: some View {
        VStack(spacing: 6) {
            if offersTrial {
                purchaseButton("Start Free Trial", trial: true)
            }
            purchaseButton(store.fullProduct.map { "Purchase App · \($0.displayPrice)" } ?? "Purchase App",
                           trial: false)
            Button { Task { await store.restore() } } label: {
                Text("Restore Purchases").frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
            }
            Button { Task { await store.retry() } } label: {
                Text("Retry App Store").frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
            }
            VStack(spacing: 8) {
                if store.loadingPrices || store.busy { ProgressView() }
                if !AppStore.canMakePayments {
                    Text("Purchases are disabled on this device. You can still restore an existing purchase.")
                } else if !store.loadingPrices {
                    if store.fullProduct == nil {
                        Text("The App Store hasn’t supplied a price. Tap Purchase App to check again. You’ll see the price before you buy.")
                    } else if offersTrial && store.trialProduct == nil {
                        Text("The free trial is unavailable. Retry the App Store or purchase full access.")
                    }
                }
                if let message = store.message {
                    Text(message).foregroundStyle(InTheme.yellow).accessibilityAddTraits(.updatesFrequently)
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .font(store.status.hasAccess ? .footnote : .body)
        .foregroundStyle(InTheme.yellow)
        .buttonStyle(.plain)
        .disabled(store.busy)
    }

    private func purchaseButton(_ title: String, trial: Bool) -> some View {
        let primary = trial == (offersTrial && (store.options.canStart || !store.options.canPurchase))
        let price = store.fullProduct?.displayPrice
        // Capture the offer as displayed, even if the price loads during the tap.
        let ready = trial ? store.options.canStart : store.options.canPurchase
        return Button {
            Task {
                if ready, let price { await store.purchase(trial: trial, displayedPrice: price) }
                else { await store.retry() }
            }
        } label: {
            Text(title)
                .fontWeight(.semibold)
                .foregroundStyle(primary ? Color.black : Color.white)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background {
                    if primary { Capsule().fill(InTheme.accent) }
                    else { Capsule().fill(.white.opacity(0.12)) }
                }
                .contentShape(Rectangle())
        }
        .disabled(!AppStore.canMakePayments || (!ready && store.loadingPrices))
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
