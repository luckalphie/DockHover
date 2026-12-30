import Foundation

func fail(_ message: String) -> Never {
    fputs("DockHover localization error: \(message)\n", stderr)
    exit(1)
}

guard CommandLine.arguments.count == 2, let bundle = Bundle(path: CommandLine.arguments[1]) else {
    fail("Missing resource bundle")
}

func translations(_ name: String) -> [String: String] {
    guard let url = bundle.url(forResource: name, withExtension: "json"),
          let data = try? Data(contentsOf: url),
          let values = try? JSONDecoder().decode([String: String].self, from: data),
          !values.isEmpty, values.values.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
        fail("Missing or invalid \(name).json")
    }
    return values
}

let english = translations("en")
let chinese = translations("zh-CN")
guard english.keys == chinese.keys else { fail("Translation keys differ") }
let pattern = try NSRegularExpression(pattern: #"%[0-9$.]*[lhzjt]*[@dfiu%]"#)
func formats(_ text: String) -> [String] {
    pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { (text as NSString).substring(with: $0.range) }
}
for (key, value) in english {
    guard formats(key) == formats(value), formats(key) == formats(chinese[key] ?? "") else {
        fail("Format mismatch for \(key)")
    }
}
