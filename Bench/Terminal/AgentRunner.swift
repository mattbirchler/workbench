import BenchKit
import Foundation

/// Asks an agent something in the background, on the account you pass,
/// for features like recaps and Brain Dump.
///
/// The agent's command-line tool is run with no tools, settings or saved
/// session (`AgentBackground.oneShot`), from an empty folder, so it only
/// reads what it's given, can't change anything, and leaves nothing in
/// your session history (an agent that saves anyway has it removed:
/// `AgentBackground.forgetOneShot`). Since there's no transcript for the Usage page to
/// read, each call reports its own tokens to `UsageLedger`.
enum AgentRunner {
    enum Failure: Error, Equatable {
        case notInstalled
        case couldNotStart
        case timedOut
        case failed(status: Int32)
        case emptyReply
        /// Stopped with a `Stopper`.
        case stopped
    }

    /// Set from the timeout timer and read after the process exits.
    private nonisolated final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isSet: Bool { lock.withLock { value } }
        func set() { lock.withLock { value = true } }
    }

    nonisolated static func ask(_ input: String, instructions: String, model: BackgroundModel = .small, timeout: TimeInterval,
                                profile: ClaudeProfile, agent: AgentID = Agents.backgroundAgent) -> String? {
        try? run(input, instructions: instructions, model: model, timeout: timeout, profile: profile, agent: agent).get()
    }

    /// Like `ask`, but says why it failed.
    nonisolated static func run(_ input: String, instructions: String, model: BackgroundModel = .small, timeout: TimeInterval,
                                profile: ClaudeProfile, agent: AgentID = Agents.backgroundAgent) -> Result<String, Failure> {
        let background = Agents.background(agent)
        let command = background.oneShot(instructions: instructions, model: model, profile: profile)
        let folder = BenchPaths.support.appendingPathComponent("recap-runs", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return execute(command, background: background, input: input, folder: folder, timeout: timeout, profile: profile)
    }

    /// Something that can stop a long run from another thread.
    nonisolated final class Stopper: @unchecked Sendable {
        private let lock = NSLock()
        private var process: Process?
        private var stopped = false

        var isStopped: Bool { lock.withLock { stopped } }

        func stop() {
            lock.withLock {
                stopped = true
                if process?.isRunning == true { process?.terminate() }
            }
        }

        fileprivate func attach(_ process: Process) -> Bool {
            lock.withLock {
                self.process = process
                return !stopped
            }
        }
    }

    /// Has one of the agent's models (its strongest, when none is named)
    /// review the code in `folder`, able to read it but not change it
    /// (`AgentBackground.deepReview`). An agent that can't be kept to
    /// reading hands the review to the standard one's strongest.
    nonisolated static func review(_ input: String, instructions: String, in folder: URL, timeout: TimeInterval,
                                   profile: ClaudeProfile, agent: AgentID = Agents.backgroundAgent, model: String? = nil,
                                   stopper: Stopper? = nil) -> Result<String, Failure> {
        var background = Agents.background(agent)
        var command = background.deepReview(instructions: instructions, model: model, profile: profile)
        if command == nil {
            background = Agents.background(.standard)
            command = background.deepReview(instructions: instructions, model: nil, profile: profile)
        }
        guard let command else { return .failure(.notInstalled) }
        return execute(command, background: background, input: input, folder: folder, timeout: timeout, profile: profile,
                       stopper: stopper)
    }

    private nonisolated static func execute(_ command: BackgroundCommand, background: any AgentBackground, input: String,
                                            folder: URL, timeout: TimeInterval, profile: ClaudeProfile,
                                            stopper: Stopper? = nil) -> Result<String, Failure> {
        Tools.resolveIfNeeded()
        guard let claude = Tools.path(background.program) else { return .failure(.notInstalled) }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: claude)
        process.arguments = command.arguments
        process.currentDirectoryURL = folder
        var environment = Tools.environment
        command.apply(to: &environment)
        process.environment = environment
        let inputPipe = Pipe(), output = Pipe()
        process.standardInput = inputPipe
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return .failure(.couldNotStart) }
        if let stopper, !stopper.attach(process) { process.terminate() }
        inputPipe.fileHandleForWriting.write(Data((command.input?(input) ?? input).utf8))
        try? inputPipe.fileHandleForWriting.close()
        let timedOut = Flag()
        let timer = DispatchWorkItem {
            if process.isRunning {
                timedOut.set()
                process.terminate()
            }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        timer.cancel()
        let printed = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        background.forgetOneShot(printed, program: claude)
        if stopper?.isStopped == true { return .failure(.stopped) }
        if timedOut.isSet { return .failure(.timedOut) }
        guard process.terminationReason == .exit, process.terminationStatus == 0 else {
            return .failure(.failed(status: process.terminationStatus))
        }
        guard let reply = background.oneShotReply(in: printed) else {
            return printed.isEmpty ? .failure(.emptyReply) : .success(printed)
        }
        if reply.isError { return .failure(.failed(status: process.terminationStatus)) }
        if let usage = reply.usage, let model = command.replyModel ?? reply.model {
            let tally = background.tally(usage: usage, model: model)
            Task { @MainActor in UsageLedger.shared.recordBackground(tally, model: model, profile: profile) }
        }
        return reply.text.isEmpty ? .failure(.emptyReply) : .success(reply.text)
    }
}
