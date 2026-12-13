import AVFoundation
import Foundation

final class Ear {
    private let engine = AVAudioEngine()
    private let worker = Process()
    private let pcm = Pipe(), events = Pipe()
    private let queue = DispatchQueue(label:"local.sayflow.pcm")
    private var pending = ""
    private var installed = false
    var onEvent: ((String)->Void)?

    func start(_ resources: URL) throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus:0)
        guard format.sampleRate > 0, format.channelCount > 0,
              let output = AVAudioFormat(commonFormat:.pcmFormatInt16,sampleRate:16000,channels:1,interleaved:false),
              let convert = AVAudioConverter(from:format,to:output) else { throw NSError(domain:"Audio",code:1) }
        worker.executableURL = URL(fileURLWithPath:try String(contentsOf:resources.appendingPathComponent("python-path"),encoding:.utf8).trimmingCharacters(in:.whitespacesAndNewlines))
        worker.arguments = ["-I","-B",resources.appendingPathComponent("listen.py").path,resources.appendingPathComponent("models").path]
        worker.standardInput = pcm
        worker.standardOutput = events
        worker.standardError = FileHandle.nullDevice
        events.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            DispatchQueue.main.async {
                guard let self else { return }
                self.pending += String(decoding:data,as:UTF8.self)
                while let end = self.pending.firstIndex(of:"\n") {
                    let event = String(self.pending[..<end])
                    self.pending.removeSubrange(...end)
                    self.onEvent?(event)
                }
            }
        }
        worker.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async { self?.onEvent?("exit") }
        }
        try worker.run()
        input.installTap(onBus:0,bufferSize:2048,format:format) { [weak self] buffer,_ in
            guard let self, let result = AVAudioPCMBuffer(pcmFormat:output,frameCapacity:AVAudioFrameCount(Double(buffer.frameLength)*16000/format.sampleRate)+128) else { return }
            var used = false
            var error: NSError?
            let status = convert.convert(to:result,error:&error) { _,state in
                if used { state.pointee = .noDataNow; return nil }
                used = true
                state.pointee = .haveData
                return buffer
            }
            guard status != .error, result.frameLength > 0, let samples = result.int16ChannelData else { return }
            let data = Data(bytes:samples[0],count:Int(result.frameLength)*2)
            self.queue.async { [weak self] in
                guard let self, self.worker.isRunning else { return }
                try? self.pcm.fileHandleForWriting.write(contentsOf:data)
            }
        }
        installed = true
        engine.prepare()
        try engine.start()
    }
    func stop() {
        onEvent = nil
        if installed { engine.inputNode.removeTap(onBus:0); installed = false }
        engine.stop()
        events.fileHandleForReading.readabilityHandler = nil
        try? pcm.fileHandleForWriting.close()
        if worker.isRunning { worker.terminate() }
    }
}
