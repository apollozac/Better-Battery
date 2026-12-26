#if !APP_STORE
import Foundation

extension BuddyInsights {
    /// Use completed, uninterrupted charges, not adapter wattage as a charging
    /// rate. Even a short sleep or hold can hide a gain between observations.
    var chargingAdvice: String? {
        guard let snapshot, snapshot.isConnectedToPower, snapshot.isCharging,
              !snapshot.isFinishingCharge, snapshot.percentage < 80,
              let current = journal.currentCharge, let watts = current.adapterWatts,
              current.end.level == snapshot.percentage, current.end.level >= current.start.level,
              (0...600).contains(date.timeIntervalSince(current.end.date)),
              current.continuouslyCharging else { return nil }

        // Compare only recent sessions in a similar part of the charge curve.
        // Avoid extrapolating through the slower top end or across a hold.
        let rates = journal.recentCharges.compactMap { charge -> Double? in
            guard charge.adapterWatts == watts, charge.continuouslyCharging,
                  charge.end.date <= current.start.date, date.timeIntervalSince(charge.end.date) <= 60 * 86400,
                  (900...3600).contains(charge.seconds), charge.gained >= 3, charge.end.level <= 80,
                  abs(charge.start.level - current.start.level) <= 15,
                  (charge.start.level - 10...charge.end.level + 10).contains(snapshot.percentage)
            else { return nil }
            return Double(charge.gained) * 900 / charge.chargingSeconds
        }.prefix(5).sorted()
        guard rates.count >= 3 else { return nil }
        let typical = (rates[(rates.count - 1) / 2] + rates[rates.count / 2]) / 2
        guard typical >= 3, rates.allSatisfy({ abs($0 - typical) <= typical * 0.25 }) else { return nil }

        let rating = L10n.tr("%@ W", watts.formatted(.number.locale(L10n.formattingLocale)))
        let expected = typical * current.chargingSeconds / 900
        if current.chargingSeconds >= 900, expected >= 5, Double(current.gained) < expected * 0.6 {
            return L10n.tr("Charging more slowly than usual for a %@ adapter. Heavy tasks can slow things down.", rating)
        }
        // Don't present a historical estimate the current readings contradict.
        guard abs(Double(current.gained) - expected) <= max(2, expected * 0.3) else { return nil }
        let projected = snapshot.percentage + Int(typical.rounded())
        guard projected <= 80 else { return nil }
        return L10n.tr("In 15 min, you could go from %@ to %@. Based on similar charges with a %@ adapter.",
                       L10n.percentage(snapshot.percentage), L10n.percentage(projected), rating)
    }
}

private extension BatteryUsageJournal.ChargeSession {
    var continuouslyCharging: Bool {
        !partial && abs(seconds - chargingSeconds) < 0.001
    }
}
#endif
