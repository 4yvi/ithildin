import RecorderCore
import Testing

private typealias Run = Markdown.Run

@Test func readsWhatTheAppWrites() {
    let blocks = Markdown.blocks("""
    # Summary: Moon base

    ## Tasks
    - [ ] Call **Mira**: *today*
    - [x] Done
      1. `a*b*` first
    Two ***strong*** words
    [00:12] Me: 2 * 3 **is** six
    [1:00:12] Собеседники: да
    ```
    # code
    ```
    ---
    """)
    #expect(blocks == [
        .heading(1, [Run("Summary: Moon base")]), .heading(2, [Run("Tasks")]),
        .item(level: 0, .check(false), [Run("Call "), Run("Mira", .bold), Run(": "), Run("today", .italic)]),
        .item(level: 0, .check(true), [Run("Done")]),
        .item(level: 1, .number("1."), [Run("a*b*", .code), Run(" first")]),
        .paragraph([Run("Two "), Run("strong", [.bold, .italic]), Run(" words")]),
        .phrase(time: "00:12", .me, name: "Me", text: "2 * 3 **is** six"),
        .phrase(time: "1:00:12", .others, name: "Собеседники", text: "да"),
        .code("# code"), .rule
    ])
    // A model may put everything into a fence.
    #expect(Markdown.blocks("```markdown\n## A\n```\nb") == [.heading(2, [Run("A")]), .paragraph([Run("b")])])
}

@Test(arguments: [
    "[a link](https://example.com) and ![a picture](x.png)", "<b>HTML</b>", "| a | b |", "> said", "2 * 3 * 4", "snake_case_name", "**open",
    "[12] Me: no time", "#hash", "`", "a ** b **", "[00:12] Nobody: hm"
])
func whatIsUnknownStaysAsItIs(text: String) {
    #expect(Markdown.blocks(text) == [.paragraph([Run(text)])])
}

@Test func nothingHidesInATextButLinesStay() {
    #expect(ReadableText.clean("a\u{202E}b\u{200B}c\u{FEFF}\n\td\r\n\u{0}e\u{2028}f") == "abc\n\td\r\ne\nf")
    #expect(ReadableText.clean("мир 👩‍💻 ❤️ a\u{200D}b 1\u{A0}000 é") == "мир 👩‍💻 ❤️ ab 1\u{A0}000 é")
}
