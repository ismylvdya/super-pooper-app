import Foundation

enum TaskLineOrder {
    static func sorted<Item>(_ items: [Item], by task: (Item) -> TaskItem) -> [Item] {
        items.sorted { (task($0).storeOrder ?? .max) < (task($1).storeOrder ?? .max) }
    }

    static func sorted(_ tasks: [TaskItem]) -> [TaskItem] {
        sorted(tasks, by: { $0 })
    }
}
