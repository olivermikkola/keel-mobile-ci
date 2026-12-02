#if DEBUG && targetEnvironment(simulator)
import Foundation

// Explicit recorded UI content only. Isolated from normal history, with no
// model, network, credential, approval or publishing operation.
enum ChatAppearanceUITestFixture {
    static func transcript() -> URL? {
        if ProcessInfo.processInfo.arguments.contains("--model-refusal-fixture") {
            return save(SavedTask(title: "Model response", automaticTitle: false,
                                  messages: [ChatMessage(role: "user", text: "A sample request"),
                                             ChatMessage(role: "assistant", text: "Apple’s on-device model declined this request.")]),
                        name: "model-refusal-fixture.json")
        }
        guard ProcessInfo.processInfo.arguments.contains("--chat-appearance-fixture") else { return nil }
        let reply = """
        Keep the optional value explicit, then handle the empty case before using it.

        ```swift
        guard let name = user.name else {
            return "Hello, there"
        }
        return "Hello, \\(name)"
        ```

        This gives each path a clear result. Nothing has been changed in your repository.

        ## Why it reads better

        - The **empty case** is handled first
        - `name` is never optional below the guard

        | Input | Greeting |
        |-------|----------|
        | nil | Hello, there |
        | "Aino" | Hello, Aino |
        """
        let task = SavedTask(title: "Handle an optional value", automaticTitle: false,
                             messages: [ChatMessage(role: "user", text: "How can I make this Swift greeting clearer?"),
                                        ChatMessage(role: "assistant", text: reply, note: "Recorded UI example · not inference")])
        return save(task, name: "chat-appearance-fixture.json")
    }

    private static func save(_ task: SavedTask, name: String) -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do { try SavedTasks(task: task).write(to: url); return url }
        catch { return nil }
    }
}
#endif
