import AppKit
import SwiftUI

@main
struct VoiceLabApp: App {
    @StateObject private var lab = LabModel()
    var body: some Scene {
        WindowGroup("Voice Lab") {
            LabView(lab: lab)
                .frame(minWidth: 980, minHeight: 760)
                .preferredColorScheme(.dark)
                .task {
                    NSApp.setActivationPolicy(.regular)
                    NSApp.activate(ignoringOtherApps: true)
                    let args = CommandLine.arguments
                    if let index = args.firstIndex(of: "--replay"), args.count > index + 1 {
                        if args.contains("--apple-only") { lab.mode = .apple }
                        if args.contains("--parakeet-only") { lab.mode = .parakeet }
                        if args.contains("--baseline") { lab.preset = .baseline }
                        lab.start(replay: URL(fileURLWithPath: args[index + 1]))
                    } else {
                        lab.prepare()
                    }
                }
                .onChange(of: lab.phase) { _, value in
                    let args = CommandLine.arguments
                    if value == "idle", let index = args.firstIndex(of: "--export"),
                        args.count > index + 1
                    {
                        lab.export(to: URL(fileURLWithPath: args[index + 1]))
                        if args.contains("--quit") { NSApp.terminate(nil) }
                    }
                }
        }
        .defaultSize(width: 1120, height: 850)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Run") {
                Button("Start recording") { lab.start() }.keyboardShortcut("r").disabled(lab.busy)
                Button("Stop recording") { lab.stop() }.keyboardShortcut(".").disabled(
                    lab.phase != "recording")
                Button("Cancel") { lab.cancel() }.keyboardShortcut(.escape, modifiers: []).disabled(
                    !lab.busy)
            }
        }
    }
}

struct LabView: View {
    @ObservedObject var lab: LabModel
    private let teal = Color(red: 0.22, green: 0.87, blue: 0.75)
    private let amber = Color(red: 1, green: 0.72, blue: 0.34)
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("VOICE LAB").font(
                            .system(size: 12, weight: .bold, design: .monospaced)
                        ).tracking(3).foregroundStyle(teal)
                        Text("Same voice. Two engines.").font(.system(size: 30, weight: .semibold))
                        Text("Apple streaming × our current Parakeet pipeline").foregroundStyle(
                            .secondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 6) {
                        Label(
                            lab.phase.capitalized,
                            systemImage: lab.phase == "recording"
                                ? "record.circle.fill" : "waveform"
                        )
                        .foregroundStyle(lab.phase == "recording" ? Color.red : teal)
                        Text("Run \(lab.runNumber) · en-US · on device").font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 12) {
                    Picker("Engines", selection: $lab.mode) {
                        ForEach(RunMode.allCases) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented).frame(width: 360).disabled(lab.busy)
                    Spacer()
                    Button("Prepare / warm engines") { lab.prepare() }.disabled(lab.busy)
                    Button("Replay audio…") { lab.replayFile() }.disabled(lab.busy)
                    if lab.busy {
                        Button("Cancel") { lab.cancel() }
                        Button("Stop", systemImage: "stop.fill") { lab.stop() }
                            .buttonStyle(.borderedProminent).tint(.red).disabled(
                                lab.phase != "recording")
                    } else {
                        Button("Start recording", systemImage: "mic.fill") { lab.start() }
                            .buttonStyle(.borderedProminent).tint(teal).foregroundStyle(.black)
                    }
                }
                HStack(spacing: 14) {
                    Picker("Parakeet preset", selection: $lab.preset) {
                        ForEach(ParakeetPreset.allCases) { Text($0.rawValue).tag($0) }
                    }.frame(width: 390).disabled(lab.busy)
                    Text(
                        "Optimized matches Sting. Previous preserves the earlier settings for comparison."
                    )
                    .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                }
                HStack(spacing: 14) {
                    Waveform(levels: lab.levels, active: lab.phase == "recording").frame(
                        width: 110, height: 28
                    ).foregroundStyle(teal)
                    Text(lab.message).font(.callout).textSelection(.enabled)
                    Spacer()
                    Text(lab.sourceLabel).font(.caption).foregroundStyle(.secondary)
                }.padding(14).background(
                    .white.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
                HStack(alignment: .top, spacing: 16) {
                    engineCard(
                        "Apple", subtitle: "SpeechAnalyzer · progressive streaming",
                        value: lab.apple, color: teal)
                    engineCard(
                        "Parakeet",
                        subtitle: "Core ML · \(lab.runPreset.rawValue) · repeated batch decode",
                        value: lab.parakeet, color: amber)
                }
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Timing waterfall").font(.title3.weight(.semibold))
                            Text(
                                "Shared clock from run start · hover a bar for its measured duration"
                            ).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Export run JSON…") { lab.export() }.disabled(
                            lab.spans.isEmpty || lab.busy)
                    }
                    TimelineView(.periodic(from: .now, by: 0.1)) { _ in
                        Waterfall(
                            spans: lab.spans,
                            elapsed: max(0.1, (lab.ended ?? monotonic()) - lab.origin),
                            stop: lab.stopped.map { $0 - lab.origin })
                    }
                }.padding(18).background(
                    .white.opacity(0.035), in: RoundedRectangle(cornerRadius: 16))
                Text(
                    "First text starts at the first audio buffer and includes silence—not the latency of an individual word. Side-by-side runs share compute; use solo runs to measure contention. Prepare warms models without opening the microphone. To test a fresh process, quit and reopen Voice Lab. Audio stays in memory; text and timings are saved only when you export."
                )
                .font(.caption).foregroundStyle(.secondary).fixedSize(
                    horizontal: false, vertical: true)
            }.padding(28)
        }.background(Color(red: 0.045, green: 0.055, blue: 0.075))
    }
    private func engineCard(_ title: String, subtitle: String, value: EngineReading, color: Color)
        -> some View
    {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(title).font(.title2.weight(.semibold)).foregroundStyle(color)
                Spacer()
                Text(value.status).font(.caption).foregroundStyle(.secondary)
            }
            Text(subtitle).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 24) {
                metric(
                    "First audio → text",
                    time: value.firstText.flatMap { text in lab.firstAudio.map { text - $0 } })
                metric(
                    "Stop → final",
                    time: value.final.flatMap { final in lab.stopped.map { final - $0 } })
                VStack(alignment: .leading, spacing: 5) {
                    Text("Text updates").font(.caption).foregroundStyle(.secondary)
                    Text("\(value.updates)").font(
                        .system(size: 21, weight: .medium, design: .monospaced))
                }
            }
            Divider().overlay(color.opacity(0.15))
            ScrollView {
                Text(value.text.isEmpty ? "Words will appear here as you speak…" : value.text)
                    .font(.system(size: 20)).foregroundStyle(
                        value.text.isEmpty ? .secondary : .primary
                    )
                    .frame(maxWidth: .infinity, alignment: .topLeading).textSelection(.enabled)
            }.frame(height: 130)
            if let error = value.error {
                Text(error).font(.caption).foregroundStyle(.red).textSelection(.enabled)
            }
        }.padding(20).frame(maxWidth: .infinity, alignment: .topLeading)
            .background(color.opacity(0.045), in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(color.opacity(0.18)))
    }
    private func metric(_ title: String, time: Double?) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(time.map { String(format: "%.0f ms", $0 * 1000) } ?? "—")
                .font(.system(size: 21, weight: .medium, design: .monospaced))
        }
    }
}

struct Waveform: View {
    let levels: [Float]
    let active: Bool
    var body: some View {
        GeometryReader { geometry in
            HStack(alignment: .center, spacing: 2) {
                ForEach(0..<24, id: \.self) { index in
                    let tail = Array(levels.suffix(24))
                    let value = index < tail.count ? CGFloat(tail[index]) : 0
                    Capsule().frame(width: 2, height: active ? max(3, min(28, value * 28)) : 3)
                }
            }.frame(width: geometry.size.width, height: geometry.size.height)
        }.accessibilityLabel(active ? "Microphone audio levels" : "Microphone inactive")
    }
}

struct Waterfall: View {
    let spans: [Span]
    let elapsed: Double
    let stop: Double?
    private let lanes = [
        "Apple setup", "Parakeet setup", "Capture", "Apple streaming", "Apple text",
        "Parakeet batching", "Parakeet inference", "Parakeet preprocessor", "Parakeet encoder",
        "Parakeet decoder + joint", "Parakeet text", "Apple finalize", "Parakeet finalize",
    ]
    private func color(_ lane: String) -> Color {
        lane.hasPrefix("Apple")
            ? Color(red: 0.22, green: 0.87, blue: 0.75)
            : lane.hasPrefix("Parakeet") ? .orange : .blue
    }
    var body: some View {
        let duration = max(1, elapsed)
        VStack(spacing: 8) {
            HStack {
                Text("STAGE").frame(width: 145, alignment: .leading)
                GeometryReader { geo in
                    ForEach(0..<5) { tick in
                        Text(String(format: "%.1f s", duration * Double(tick) / 4))
                            .position(
                                x: max(
                                    20, min(geo.size.width - 20, geo.size.width * Double(tick) / 4)),
                                y: 8)
                    }
                }
            }.font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary).frame(
                height: 18)
            ForEach(lanes, id: \.self) { lane in
                HStack(spacing: 10) {
                    Text(lane == "Parakeet decoder + joint" ? "P. decoder + joint" : lane).font(
                        .system(size: 11, design: .monospaced)
                    ).foregroundStyle(.secondary)
                        .frame(width: 145, alignment: .leading)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 3).fill(.white.opacity(0.025))
                            ForEach(0..<5) { tick in
                                Rectangle().fill(.white.opacity(0.07)).frame(width: 1)
                                    .offset(x: geo.size.width * Double(tick) / 4)
                            }
                            if let stop {
                                Rectangle().fill(.red.opacity(0.5)).frame(width: 1).offset(
                                    x: geo.size.width * stop / duration)
                            }
                            ForEach(spans.filter { $0.lane == lane }) { span in
                                let end = span.end ?? elapsed
                                let width = max(
                                    3, geo.size.width * max(0, end - span.start) / duration)
                                RoundedRectangle(cornerRadius: 3).fill(color(lane).opacity(0.8))
                                    .frame(width: width, height: 14).offset(
                                        x: geo.size.width * span.start / duration
                                    )
                                    .help(
                                        "\(span.label) · \(String(format: "%.0f ms", max(0, end - span.start) * 1000)) · at \(String(format: "%.0f ms", span.start * 1000))"
                                    )
                            }
                        }
                    }.frame(height: 20)
                }
            }
            HStack {
                Text("Bars = measured spans   ·   Thin marks = text updates   ·   Red line = stop")
                Spacer()
                Text(String(format: "%.2f s total", elapsed)).monospacedDigit()
            }.font(.caption2).foregroundStyle(.secondary).padding(.top, 5)
        }
    }
}
