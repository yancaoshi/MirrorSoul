import AVFoundation
import Foundation
import Observation
import Speech

/// Live on-device speech-to-text for voice capture (PRD B9). Audio is never stored.
@MainActor
@Observable
final class SpeechRecognizer {
    enum State: Equatable {
        case idle
        case listening
        /// The user is thinking; what was said so far is kept.
        case paused
        case denied
        case unavailable
        case failed
    }

    private(set) var state: State = .idle
    /// Everything said so far, across pauses.
    var transcript: String { assembler.text }
    private var assembler = TranscriptAssembler()
    /// 0…1 input level for the meter.
    private(set) var level: Float = 0

    /// New for every start: a kept one remembers the microphone it first saw and fails when that changes.
    private var audioEngine = AVAudioEngine()
    private var watchers: [NSObjectProtocol] = []
    /// The audio tap feeds whichever request is current, so a new recognition can take over without a gap.
    private let feed = AudioFeed()
    /// Results of an earlier recognition are ignored once a new one began.
    private var round = 0
    private var finishing: CheckedContinuation<Void, Never>?
    private var task: SFSpeechRecognitionTask?
    private var recognizer: SFSpeechRecognizer?

    /// Asks for microphone and speech permission; false if either is refused.
    func requestPermissions() async -> Bool {
        #if DEBUG
        if DeveloperLaunchOptions.samplesSpeech { return true }
        #endif
        let speechStatus: SFSpeechRecognizerAuthorizationStatus = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
        guard speechStatus == .authorized else {
            state = .denied
            return false
        }
        let micGranted = await AVAudioApplication.requestRecordPermission()
        if !micGranted { state = .denied }
        return micGranted
    }

    /// `text` is what is already there (typed, or said before): new words are added to it.
    func start(after text: String = "") {
        stopEngine()
        assembler = TranscriptAssembler(startingWith: text)
        listen()
    }

    private func listen() {
        level = 0
        #if DEBUG
        if DeveloperLaunchOptions.samplesSpeech { return speakSample() }
        #endif
        let locale = Locale(identifier: Locale.preferredLanguages.first ?? Locale.current.identifier)
        guard let recognizer = SFSpeechRecognizer(locale: locale) ?? SFSpeechRecognizer(), recognizer.isAvailable else {
            state = .unavailable
            return
        }
        self.recognizer = recognizer
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            audioEngine = AVAudioEngine()
            let input = audioEngine.inputNode
            let format = input.outputFormat(forBus: 0)
            // No usable microphone (a phone call has it, or there is none): tapping it would crash.
            guard format.sampleRate > 0, format.channelCount > 0 else {
                state = .unavailable
                stopEngine()
                return
            }
            recognize()
            watch()
            let feed = feed
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
                feed.append(buffer)
                let level = Self.rmsLevel(buffer)
                Task { @MainActor in self?.level = level }
            }
            audioEngine.prepare()
            try audioEngine.start()
            state = .listening
        } catch {
            state = .failed
            stopEngine()
        }
    }

    /// Starts one recognition. They end by themselves (a long silence, a time limit); while the user is still
    /// speaking the next one follows at once.
    private func recognize() {
        guard let recognizer else { return }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        request.addsPunctuation = true
        feed.request = request
        round += 1
        let round = round
        let began = Date()
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let stretchEnded = result?.speechRecognitionMetadata != nil
            let ended = error != nil || (result?.isFinal ?? false)
            Task { @MainActor in
                guard let self, self.round == round else { return }
                if let text { self.assembler.update(text, endsStretch: stretchEnded) }
                guard ended else { return }
                if let finishing = self.finishing {
                    self.finishing = nil
                    finishing.resume()
                } else if self.state == .listening {
                    self.assembler.close()
                    // One that fails straight away would fail again: stop instead of spinning.
                    if error != nil, Date().timeIntervalSince(began) < 1 {
                        self.state = .failed
                        self.stopEngine()
                    } else {
                        self.recognize()
                    }
                }
            }
        }
    }

    /// A phone call pauses; headphones coming or going only swap the microphone.
    private func watch() {
        let center = NotificationCenter.default
        watchers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let began = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue
            if began { Task { @MainActor in await self?.pause() } }
        })
        watchers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange, object: audioEngine, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.state == .listening else { return }
                self.assembler.close()
                self.stopEngine()
                self.listen()
            }
        })
    }

    func pause() async {
        guard state == .listening else { return }
        state = .paused
        await settle()
    }

    func resume() {
        guard state == .paused else { return }
        listen()
    }

    /// Stops listening and returns everything said, including the last words.
    func finish() async -> String {
        if state == .listening {
            state = .idle
            await settle()
        } else if state == .paused {
            state = .idle
        }
        return transcript
    }

    /// Ends the current recognition and gives it a moment to deliver the last words.
    private func settle() async {
        if audioEngine.isRunning { audioEngine.stop() }
        level = 0
        if task != nil {
            let round = round
            await withCheckedContinuation { continuation in
                finishing = continuation
                feed.request?.endAudio()
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1.5))
                    guard self.round == round, let finishing = self.finishing else { return }
                    self.finishing = nil
                    finishing.resume()
                }
            }
        }
        assembler.close()
        // A cancel or a new start during the wait has already cleaned up.
        if state == .paused || state == .idle { stopEngine() }
    }

    func cancel() {
        stopEngine()
        assembler = TranscriptAssembler()
        state = .idle
    }

    private func stopEngine() {
        watchers.forEach(NotificationCenter.default.removeObserver)
        watchers = []
        round += 1
        if let finishing {
            self.finishing = nil
            finishing.resume()
        }
        task?.cancel()
        task = nil
        feed.request = nil
        if audioEngine.isRunning { audioEngine.stop() }
        audioEngine.inputNode.removeTap(onBus: 0)
        level = 0
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    #if DEBUG
    /// Scripted speech for simulators and UI tests, which have no microphone: it starts over after a pause,
    /// as the real recognizer does.
    private func speakSample() {
        state = .listening
        round += 1
        let round = round
        Task { @MainActor in
            for sentence in ["Lunch was 35 on my Visa.", "Then I walked along the river for an hour.",
                             "The light was beautiful and nobody was around.", "I should do this more often."] {
                let words = sentence.split(separator: " ")
                for count in 1...words.count {
                    try? await Task.sleep(for: .milliseconds(120))
                    guard self.round == round, state == .listening else { return }
                    level = Float.random(in: 0.2...0.9)
                    assembler.update(words.prefix(count).joined(separator: " "))
                }
                level = 0
                try? await Task.sleep(for: .milliseconds(600))
            }
        }
    }
    #endif

    nonisolated private static func rmsLevel(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let channel = buffer.floatChannelData?[0] else { return 0 }
        let count = Int(buffer.frameLength)
        guard count > 0 else { return 0 }
        var sum: Float = 0
        for index in 0..<count {
            sum += channel[index] * channel[index]
        }
        let rms = (sum / Float(count)).squareRoot()
        return min(1, rms * 12)
    }
}

/// Written on the main actor, read on the audio thread.
private final class AudioFeed: @unchecked Sendable {
    private let lock = NSLock()
    private var current: SFSpeechAudioBufferRecognitionRequest?

    var request: SFSpeechAudioBufferRecognitionRequest? {
        get { lock.withLock { current } }
        set { lock.withLock { current = newValue } }
    }

    func append(_ buffer: AVAudioPCMBuffer) { request?.append(buffer) }
}
