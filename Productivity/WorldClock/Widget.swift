import StackbarKit
import Foundation

extension WorldClock {
    private static let widgetBackdrop = Paint.color(HexColor("#101522", dark: "#090C14"))

    var widget: ViewContent { widget(.medium) }

    @ViewBuilder func widget(_ size: WidgetSize) -> ViewContent {
        switch size {
        case .small: smallWidget
        case .medium: mediumWidget
        case .large: largeWidget
        }
    }

    @ViewBuilder private var smallWidget: ViewContent {
        let zone = (menuBarZone == Self.here ? validZones.first : shownZone) ?? .current
        let sky = Sky(hour: hour(in: zone, at: realNow))
        let working = isWorking(zone, at: realNow)
        ZStack {
            Rectangle().fill(sky.paint)
            VStack(spacing: Space.xs) {
                HStack(spacing: Space.xs) {
                    Image(systemName: sky.symbol).font(size: 16, weight: .semibold).symbolRendering(.multicolor)
                    Spacer(minLength: 0)
                    if working { Circle().fill(.color(HexColor("#4ADE80"))).frame(width: 7, height: 7) }
                }
                Text(city(zone.identifier)).typography(.headline)
                Spacer(minLength: 0)
                Clock(use24Hour ? "HH:mm" : "h:mm a", timeZone: zone).typography(Typography(size: 32, weight: .bold, design: .rounded, monospacedDigit: true))
                Text(compactOffset(for: zone) + (working ? " · working" : "")).typography(.caption).opacity(0.85)
            }
            .foreground(.onMedia)
            .padding(Space.m + 2)
            .frame(fillWidth: true, fillHeight: true, alignment: .topLeading)
        }
    }

    @ViewBuilder private var mediumWidget: ViewContent {
        ZStack {
            Rectangle().fill(Self.widgetBackdrop)
            Grid(columns: 2, spacing: 6) {
                ForEach(Array(validZones.prefix(4))) { zone in
                    let sky = Sky(hour: hour(in: zone, at: realNow))
                    let working = isWorking(zone, at: realNow)
                    VStack(spacing: 2) {
                        HStack(spacing: Space.xs) {
                            Image(systemName: sky.symbol).font(size: 11, weight: .semibold).symbolRendering(.multicolor)
                            Text(city(zone.identifier)).typography(.caption).opacity(0.9)
                            Spacer(minLength: 0)
                            if working { Circle().fill(.color(HexColor("#4ADE80"))).frame(width: 6, height: 6) }
                        }
                        Spacer(minLength: 0)
                        Clock(use24Hour ? "HH:mm" : "h:mm a", timeZone: zone).typography(Typography(size: 21, weight: .bold, design: .rounded, monospacedDigit: true))
                        Text(compactOffset(for: zone)).typography(Typography(size: 10, weight: .medium)).opacity(0.75)
                    }
                    .foreground(.onMedia)
                    .padding(horizontal: 10, vertical: 8)
                    .frame(fillWidth: true, fillHeight: true, alignment: .topLeading)
                    .background(sky.paint, in: .roundedRectangle(cornerRadius: 14))
                }
            }
            .padding(8)
            .frame(fillWidth: true, fillHeight: true)
        }
    }

    @ViewBuilder private var largeWidget: ViewContent {
        ZStack {
            Rectangle().fill(Self.widgetBackdrop)
            VStack(spacing: 6) {
                ForEach(Array(validZones.prefix(4))) { zone in
                    let sky = Sky(hour: hour(in: zone, at: realNow))
                    let working = isWorking(zone, at: realNow)
                    VStack(spacing: Space.xs + 2) {
                        HStack(spacing: Space.s) {
                            Image(systemName: sky.symbol).font(size: 16, weight: .semibold).symbolRendering(.multicolor)
                            VStack(spacing: 1) {
                                HStack(spacing: Space.xs) {
                                    Text(city(zone.identifier)).typography(.headline)
                                    if working { Circle().fill(.color(HexColor("#4ADE80"))).frame(width: 6, height: 6) }
                                }
                                Text(subtitle(for: zone, at: realNow) + (working ? " · working" : "")).typography(.caption).opacity(0.82)
                            }
                            Spacer(minLength: 0)
                            Clock(use24Hour ? "HH:mm" : "h:mm a", timeZone: zone).typography(Typography(size: 22, weight: .bold, design: .rounded, monospacedDigit: true))
                        }
                        hoursBar(workingHoursOnYourDay(zone), now: hour(in: .current, at: realNow) / 24, width: 294)
                    }
                    .foreground(.onMedia)
                    .padding(horizontal: Space.m, vertical: Space.s + 2)
                    .frame(fillWidth: true, fillHeight: true, alignment: .leading)
                    .background(sky.paint, in: .roundedRectangle(cornerRadius: 13))
                }
            }
            .padding(10)
            .frame(fillWidth: true, fillHeight: true, alignment: .topLeading)
        }
    }

    private func compactOffset(for zone: TimeZone) -> String {
        let difference = zone.secondsFromGMT(for: realNow) - TimeZone.current.secondsFromGMT(for: realNow)
        let hours = Double(difference) / 3600
        let offset = difference == 0 ? "Same" : String(format: "%@%gh", hours > 0 ? "+" : "−", abs(hours))
        let theirs = day(in: zone, at: realNow), ours = day(in: .current, at: realNow)
        return offset + (theirs == ours ? "" : theirs > ours ? " · +1d" : " · −1d")
    }
}
