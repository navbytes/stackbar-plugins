import StackbarKit
import Foundation

extension UpNext {
    @ViewBuilder var widget: ViewContent { widget(.medium) }

    @ViewBuilder func widget(_ size: WidgetSize) -> ViewContent {
        switch size {
        case .small: smallWidget
        case .medium: mediumWidget
        case .large: largeWidget
        }
    }

    @ViewBuilder private var smallWidget: ViewContent {
        let now = Date()
        if let event = focus(now: now) {
            ZStack {
                Rectangle().fill(stage(for: event))
                VStack(spacing: Space.xs) {
                    HStack(alignment: .center, spacing: Space.xs) {
                        VStack(spacing: 1) {
                            Text(event.start <= now ? "NOW" : "NEXT").typography(.overline).opacity(0.85)
                            Text(Self.time(event.start)).typography(.captionNumber).opacity(0.9)
                        }
                        Spacer(minLength: 0)
                        if event.start <= now {
                            ZStack {
                                Circle().stroke(.hex("#FFFFFF40"), lineWidth: 3.5)
                                ProgressBar(timing: TimeRange(start: event.start, end: event.end), style: .ring(lineWidth: 3.5)).foreground(.onMedia)
                                Text(Self.span(event.end.timeIntervalSince(now))).typography(Typography(size: 10, weight: .bold, design: .rounded, monospacedDigit: true))
                            }
                            .frame(width: 36, height: 36)
                        }
                    }
                    Text(Self.clipped(event.title, 26)).typography(.headline)
                    Spacer(minLength: 0)
                    if let link = Self.meetingLink(for: event) {
                        ActionButton("Join", symbol: "video.fill", theme: theme, prominent: true, fillWidth: true, key: "join-widget") { self.join(event) }
                        Text(link.service).typography(Typography(size: 10)).opacity(0.75)
                    } else if let next = upcoming(now: now).first(where: { $0.id != event.id }) {
                        Text("Then \(Self.time(next.start))").typography(.caption).opacity(0.8)
                    }
                }
                .foreground(.onMedia)
                .padding(Space.m)
                .frame(fillWidth: true, fillHeight: true, alignment: .topLeading)
            }
        } else {
            VStack(spacing: Space.xs) {
                IconTile("sun.max.fill", theme: .amber, size: 32)
                Spacer(minLength: 0)
                Text("Nothing else").typography(.headline)
                Text("Enjoy the focus time").role(.secondary).typography(.caption)
            }
            .frame(fillWidth: true, fillHeight: true, alignment: .topLeading)
        }
    }

    @ViewBuilder private var mediumWidget: ViewContent {
        let now = Date()
        if let event = focus(now: now) {
            ZStack {
                Rectangle().fill(stage(for: event))
                VStack(spacing: Space.s) {
                    HStack(alignment: .center, spacing: Space.m) {
                        VStack(spacing: Space.xxs) {
                            Text("\(event.start <= now ? "NOW" : "NEXT") · \(Self.time(event.start))").typography(.overline).opacity(0.85)
                            Text(Self.clipped(event.title, 30)).typography(Typography(size: 17, weight: .bold))
                            if let next = upcoming(now: now).first(where: { $0.id != event.id }) {
                                Text("Then \(Self.time(next.start))  \(Self.clipped(next.title, 26))").typography(.caption).opacity(0.8)
                            }
                        }
                        .frame(fillWidth: true, alignment: .leading)
                        clock(event, now: now)
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: Space.s) {
                        if let link = Self.meetingLink(for: event) {
                            ActionButton("Join on \(link.service)", symbol: "video.fill", theme: theme, prominent: true, key: "join-widget") { self.join(event) }
                        }
                        Spacer(minLength: 0)
                        Text(Self.time(event.end)).typography(.captionNumber).opacity(0.7)
                    }
                }
                .foreground(.onMedia)
                .padding(Space.l)
                .frame(fillWidth: true, fillHeight: true, alignment: .topLeading)
            }
        } else {
            HStack(spacing: Space.m) {
                IconTile("sun.max.fill", theme: .amber, size: 42)
                VStack(spacing: Space.xxs) {
                    Text("Nothing else today").typography(.title)
                    Text("Enjoy the focus time").role(.secondary).typography(.caption)
                }
                .frame(fillWidth: true, alignment: .leading)
            }
            .frame(fillWidth: true, fillHeight: true, alignment: .leading)
        }
    }

    @ViewBuilder private var largeWidget: ViewContent {
        let now = Date()
        if let event = focus(now: now) {
            let later = Array(upcoming(now: now).filter { $0.id != event.id }.prefix(4))
            ZStack {
                Rectangle().fill(stage(for: event))
                VStack(spacing: Space.m) {
                    HStack(alignment: .center, spacing: Space.m) {
                        VStack(spacing: Space.xxs) {
                            Text("\(event.start <= now ? "NOW" : "NEXT") · \(Self.time(event.start))–\(Self.time(event.end))").typography(.overline).opacity(0.85)
                            Text(Self.clipped(event.title, 32)).typography(Typography(size: 18, weight: .bold))
                            if let link = Self.meetingLink(for: event) {
                                ActionButton("Join on \(link.service)", symbol: "video.fill", theme: theme, prominent: true, key: "join-widget") { self.join(event) }
                                    .padding(EdgeInsets(top: Space.xs, leading: 0, bottom: 0, trailing: 0))
                            }
                        }
                        .frame(fillWidth: true, alignment: .leading)
                        clock(event, now: now)
                    }
                    if !later.isEmpty {
                        Rectangle().fill(.hex("#FFFFFF26")).frame(height: 1)
                        VStack(spacing: Space.s) {
                            Text("LATER TODAY").typography(.overline).opacity(0.75)
                            ForEach(later) { item in
                                HStack(spacing: Space.s) {
                                    Text(Self.time(item.start)).typography(.captionNumber).opacity(0.8).frame(width: 58, alignment: .leading)
                                    Text(Self.clipped(item.title, 28)).typography(.headline)
                                    Spacer(minLength: 0)
                                    if Self.meetingLink(for: item) != nil {
                                        Image(systemName: "video.fill").font(size: 10).opacity(0.75)
                                    }
                                }
                                .padding(horizontal: Space.s + 2, vertical: Space.s - 1)
                                .background(.hex("#FFFFFF14"), in: .roundedRectangle(cornerRadius: Radius.medium))
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .foreground(.onMedia)
                .padding(Space.l)
                .frame(fillWidth: true, fillHeight: true, alignment: .topLeading)
            }
        } else {
            VStack(spacing: Space.s) {
                IconTile("sun.max.fill", theme: .amber, size: 42)
                Text("Nothing else today").typography(.title)
                Text("Enjoy the focus time").role(.secondary).typography(.caption)
            }
            .frame(fillWidth: true, fillHeight: true, alignment: .center)
        }
    }
}
