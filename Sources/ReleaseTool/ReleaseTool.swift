import Darwin
import Foundation

@main
struct ReleaseTool {
    static func main() async {
        do {
            let command = try ToolCommand(Array(CommandLine.arguments.dropFirst()))
            let repository = try Repository(at: URL(filePath: FileManager.default.currentDirectoryPath))
            switch command {
                case .build(let options): _ = try await repository.build(options.plan(of: repository))
                case .publish(let options): try await repository.publish(options)
            }
        } catch {
            print("ERROR: \(error)")
            exit(1)
        }
    }
}
