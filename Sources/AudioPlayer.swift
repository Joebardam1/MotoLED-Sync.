import Foundation
import AVFoundation
import Accelerate

struct AudioTrack: Identifiable {
    let id: String
    let name: String
    let url: URL
    init(url: URL) { self.id = url.lastPathComponent; self.name = url.deletingPathExtension().lastPathComponent; self.url = url }
}

@MainActor final class AudioPlayer: ObservableObject {
    @Published var tracks: [AudioTrack] = []
    @Published var currentIndex = -1
    @Published var isPlaying = false
    @Published var status = "Prêt"
    @Published var progress = 0.0
    @Published var analysisLevel = 0.0
    @Published var bass = 0.0
    @Published var mids = 0.0
    @Published var treble = 0.0
    @Published var elapsedText = "0:00"
    @Published var durationText = "0:00"

    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private var file: AVAudioFile?
    private var timer: Timer?
    private var duration: Double = 0
    private var scheduledStartFrame: AVAudioFramePosition = 0
    private var playbackStartHostTime: UInt64 = 0
    private var currentFrame: AVAudioFramePosition = 0
    private var fftSetup: vDSP_DFT_Setup?
    private let fftSize = 2048
    private var latestBands = (level: 0.0, bass: 0.0, mids: 0.0, treble: 0.0)

    var currentTitle: String { tracks.indices.contains(currentIndex) ? tracks[currentIndex].name : "Aucun morceau sélectionné" }
    private var documents: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }

    init() {
        fftSetup = vDSP_DFT_zop_CreateSetup(nil, vDSP_Length(fftSize), .forward)
        loadLibrary()
        engine.attach(node)
    }

    deinit {
        timer?.invalidate()
        if let fftSetup { vDSP_DFT_DestroySetup(fftSetup) }
    }

    private func loadLibrary() {
        let urls = (try? FileManager.default.contentsOfDirectory(at: documents, includingPropertiesForKeys: nil)) ?? []
        tracks = urls.filter { ["mp3", "m4a", "aac", "wav", "aif", "aiff", "caf", "flac"] .contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }
            .map(AudioTrack.init(url:))
    }

    func addFiles(_ urls: [URL]) {
        var added = 0
        for source in urls {
            let access = source.startAccessingSecurityScopedResource()
            defer { if access { source.stopAccessingSecurityScopedResource() } }
            var destination = documents.appendingPathComponent(source.lastPathComponent)
            if FileManager.default.fileExists(atPath: destination.path) {
                let base = source.deletingPathExtension().lastPathComponent
                let ext = source.pathExtension
                destination = documents.appendingPathComponent("\(base)-\(UUID().uuidString.prefix(6)).\(ext)")
            }
            do { try FileManager.default.copyItem(at: source, to: destination); tracks.append(AudioTrack(url: destination)); added += 1 }
            catch { status = "Erreur d’import : \(error.localizedDescription)" }
        }
        status = "\(added) fichier(s) ajouté(s)"
        if currentIndex == -1, !tracks.isEmpty { play(index: 0) }
    }

    func play(index: Int) {
        guard tracks.indices.contains(index) else { return }
        stopPlayback()
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.allowBluetooth, .allowAirPlay])
            try session.setActive(true)
            let audioFile = try AVAudioFile(forReading: tracks[index].url)
            file = audioFile
            duration = Double(audioFile.length) / audioFile.processingFormat.sampleRate
            currentFrame = 0
            currentIndex = index
            durationText = format(duration)
            let format = audioFile.processingFormat
            engine.disconnectNodeOutput(node)
            engine.connect(node, to: engine.mainMixerNode, format: format)
            installAnalysisTap()
            if !engine.isRunning { try engine.start() }
            schedule(from: 0)
            node.play()
            isPlaying = true
            status = "Lecture locale : \(tracks[index].name)"
            startTimer()
        } catch { status = "Lecture impossible : \(error.localizedDescription)"; isPlaying = false }
    }

    private func schedule(from frame: AVAudioFramePosition) {
        guard let file else { return }
        let remaining = file.length - frame
        guard remaining > 0 else { next(); return }
        scheduledStartFrame = frame
        node.scheduleSegment(file, startingFrame: frame, frameCount: AVAudioFrameCount(min(remaining, AVAudioFramePosition(UInt32.max))), at: nil, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isPlaying else { return }
                self.next()
            }
        }
    }

    private func installAnalysisTap() {
        let mixer = engine.mainMixerNode
        mixer.removeTap(onBus: 0)
        mixer.installTap(onBus: 0, bufferSize: AVAudioFrameCount(fftSize), format: mixer.outputFormat(forBus: 0)) { [weak self] buffer, _ in
            guard let self, let channel = buffer.floatChannelData?[0] else { return }
            let count = min(Int(buffer.frameLength), self.fftSize)
            guard count > 0 else { return }
            var windowed = [Float](repeating: 0, count: self.fftSize)
            var window = [Float](repeating: 0, count: self.fftSize)
            vDSP_hann_window(&window, vDSP_Length(self.fftSize), Int32(vDSP_HANN_NORM))
            vDSP_vmul(channel, 1, window, 1, &windowed, 1, vDSP_Length(count))
            var realIn = windowed
            var imagIn = [Float](repeating: 0, count: self.fftSize)
            var realOut = [Float](repeating: 0, count: self.fftSize)
            var imagOut = [Float](repeating: 0, count: self.fftSize)
            guard let setup = self.fftSetup else { return }
            realIn.withUnsafeBufferPointer { ri in
                imagIn.withUnsafeBufferPointer { ii in
                    realOut.withUnsafeMutableBufferPointer { ro in
                        imagOut.withUnsafeMutableBufferPointer { io in
                            vDSP_DFT_Execute(setup, ri.baseAddress!, ii.baseAddress!, ro.baseAddress!, io.baseAddress!)
                        }
                    }
                }
            }
            var magnitudes = [Float](repeating: 0, count: self.fftSize / 2)
            realOut.withUnsafeMutableBufferPointer { real in
                imagOut.withUnsafeMutableBufferPointer { imag in
                    magnitudes.withUnsafeMutableBufferPointer { out in
                        var split = DSPSplitComplex(realp: real.baseAddress!, imagp: imag.baseAddress!)
                        vDSP_zvabs(&split, 1, out.baseAddress!, 1, vDSP_Length(self.fftSize / 2))
                    }
                }
            }
            let rate = buffer.format.sampleRate
            func band(_ low: Double, _ high: Double) -> Double {
                let lo = max(1, Int(low * Double(self.fftSize) / rate))
                let hi = min(magnitudes.count - 1, Int(high * Double(self.fftSize) / rate))
                guard hi >= lo else { return 0 }
                let avg = magnitudes[lo...hi].reduce(0, +) / Float(hi - lo + 1)
                return min(1, max(0, Double(avg) * 5.0))
            }
            let bass = band(40, 250), mids = band(250, 2000), treble = band(2000, 9000)
            let level = min(1, max(0, (bass + mids + treble) / 3))
            Task { @MainActor in self.latestBands = (level, bass, mids, treble) }
        }
    }

    func togglePlayback() {
        guard currentIndex >= 0 else { if !tracks.isEmpty { play(index: 0) }; return }
        if isPlaying {
            currentFrame = frameAtCurrentTime()
            node.pause(); isPlaying = false; timer?.invalidate()
        } else {
            guard let file else { play(index: currentIndex); return }
            node.stop(); schedule(from: currentFrame)
            if !engine.isRunning { try? engine.start() }
            node.play(); isPlaying = true; startTimer()
        }
    }

    func seek() {
        guard let file else { return }
        currentFrame = AVAudioFramePosition(progress * Double(file.length))
        let resume = isPlaying
        node.stop(); schedule(from: currentFrame)
        if resume { node.play() }
    }
    func previous() { guard !tracks.isEmpty else { return }; play(index: max(0, currentIndex - 1)) }
    func next() { guard !tracks.isEmpty else { return }; play(index: (currentIndex + 1) % tracks.count) }

    private func frameAtCurrentTime() -> AVAudioFramePosition {
        guard let file else { return currentFrame }
        let elapsed = max(0, min(duration, Double(progress) * duration))
        return min(file.length, AVAudioFramePosition(elapsed * file.processingFormat.sampleRate))
    }
    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isPlaying else { return }
                self.analysisLevel = self.latestBands.level; self.bass = self.latestBands.bass
                self.mids = self.latestBands.mids; self.treble = self.latestBands.treble
                if let file = self.file {
                    let elapsed = min(self.duration, Double(self.currentFrame) / file.processingFormat.sampleRate + self.nodeTimeElapsed())
                    self.progress = self.duration > 0 ? elapsed / self.duration : 0
                    self.elapsedText = self.format(elapsed)
                }
            }
        }
    }
    private func nodeTimeElapsed() -> Double {
        guard let time = node.lastRenderTime, let playerTime = node.playerTime(forNodeTime: time) else { return 0 }
        return Double(playerTime.sampleTime) / playerTime.sampleRate
    }
    private func stopPlayback() { timer?.invalidate(); node.stop(); isPlaying = false; progress = 0; currentFrame = 0 }
    private func format(_ seconds: TimeInterval) -> String { String(format: "%d:%02d", Int(seconds)/60, Int(seconds)%60) }
}
