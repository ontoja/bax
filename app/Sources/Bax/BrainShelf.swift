import SwiftUI

struct BookPlan: Equatable {
    struct Book: Equatable {
        let note: Note
        let box: CGRect
        let nook: Int
        let order: Int
    }

    struct Nook: Equatable {
        let name: String
        let count: Int
        let frame: CGRect
        let board: CGRect
    }

    static let top: CGFloat = 124
    static let board: CGFloat = 24
    private static let side: CGFloat = 20
    private static let wall: CGFloat = 8

    let frame: CGRect
    let height: CGFloat
    let books: [Book]
    let nooks: [Nook]

    init(notes: [Note], width: CGFloat) {
        let across = width >= 560 ? 3 : 2
        let shelves = Self.sort(notes, most: across * 2)
        let rows = shelves.count > across ? 2 : 1
        let deep: CGFloat = rows == 1 ? 128 : 104
        let tall = CGFloat(rows) * (deep + Self.board) + Self.wall
        frame = CGRect(x: Self.side, y: Self.top, width: max(0, width - 2 * Self.side), height: tall)
        height = Self.top + tall + 20
        var (books, nooks): ([Book], [Nook]) = ([], [])
        for row in 0 ..< rows {
            let line = Array(shelves.dropFirst(row * across).prefix(across))
            let cell = (frame.width - Self.wall) / CGFloat(max(1, line.count))
            for (column, shelf) in line.enumerated() {
                let left = (frame.minX + Self.wall + cell * CGFloat(column)).rounded()
                let hole = CGRect(x: left, y: frame.minY + Self.wall + CGFloat(row) * (deep + Self.board), width: (cell - Self.wall).rounded(), height: deep)
                let board = CGRect(x: hole.minX, y: hole.maxY, width: hole.width, height: Self.board)
                nooks.append(Nook(name: shelf.name, count: shelf.notes.count, frame: hole, board: board))
                var edge = hole.minX + 6
                for (order, note) in shelf.notes.enumerated() {
                    let seed = Tint.number(note.path)
                    let wide = CGFloat(12 + seed % 5 * 2)
                    guard edge + wide <= hole.maxX - 6 else { break }
                    let high = (deep * (0.56 + CGFloat(seed / 7 % 5) * 0.06)).rounded()
                    books.append(Book(note: note, box: CGRect(x: edge, y: hole.maxY - high, width: wide, height: high), nook: nooks.count - 1, order: order))
                    edge += wide + (seed / 11 % 6 == 0 ? 7 : 1)
                }
            }
        }
        self.books = books
        self.nooks = nooks
    }

    func book(at point: CGPoint) -> Book? {
        books.first { book in
            let hole = nooks[book.nook].frame
            return CGRect(x: book.box.minX - 1, y: hole.minY, width: book.box.width + 2, height: hole.height).contains(point)
        }
    }

    static func slot(of note: Note, in notes: [Note]) -> Int {
        sort(notes, most: 6).firstIndex { $0.notes.contains(note) } ?? 0
    }

    private static func sort(_ notes: [Note], most: Int) -> [(name: String, notes: [Note])] {
        let groups = Dictionary(grouping: notes) { $0.folder.split(separator: "/").first.map(String.init) ?? "" }
        var shelves = groups.map { (name: $0.key.isEmpty ? "Loose notes" : $0.key.replacing("_", with: " "), notes: $0.value) }
            .sorted { ($0.notes.count, $1.name) > ($1.notes.count, $0.name) }
        if shelves.count > most {
            let rest = shelves[(most - 1)...].flatMap(\.notes)
            shelves = shelves.prefix(most - 1) + [(name: "Other folders", notes: rest)]
        }
        if shelves.isEmpty { shelves = [(name: "Empty", notes: [])] }
        return shelves.map { ($0.name, $0.notes.sorted { $0.updated > $1.updated }) }
    }
}

extension Note {
    var name: String { title.replacing("_", with: " ") }
}

struct BrainShelf: View {
    @Environment(Store.self) private var store
    let notes: [Note]
    let lit: Set<String>?
    var lists = false

    private var latest: [Note] { Array(notes.sorted { $0.updated > $1.updated }.prefix(6)) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                PageTitle(title: "What bax remembers", about: "Every shelf is a folder and every book a note. Point at a book to see its name, and click it to read.")
                BookHero(notes: notes, lit: lit) { store.openNote($0.path) }
                if !latest.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        SectionTitle("Latest")
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 14, alignment: .top)], alignment: .leading, spacing: 14) {
                            ForEach(latest) { note in NoteCard(note: note, slot: BookPlan.slot(of: note, in: notes)) { store.openNote(note.path) } }
                        }
                    }
                }
                if lists, notes.count > latest.count {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionTitle("All notes")
                        NoteRows(notes: notes).padding(.horizontal, -10)
                    }
                }
            }
            .frame(maxWidth: 940, alignment: .leading)
            .padding(28)
            .frame(maxWidth: .infinity)
        }
    }
}

struct NoteCard: View {
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var hovering = false
    let note: Note
    let slot: Int
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 14) {
                SwiftUI.Canvas { context, size in
                    BookScene.book(context, CGRect(x: 5, y: 2, width: 20, height: size.height - 2), color: Theme.series(slot), seed: Tint.number(note.path))
                }
                .frame(width: 30, height: 46)
                .rotationEffect(.degrees(hovering ? -9 : 0), anchor: .bottom)
                .animation(still ? nil : .bouncy(duration: 0.3), value: hovering)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(note.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    if !note.folder.isEmpty { Text(note.folder).font(Theme.small).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.head) }
                    Text(Date(timeIntervalSince1970: TimeInterval(note.updated)), format: .relative(presentation: .named))
                        .font(Theme.small)
                        .foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .background(hovering ? Theme.raised : Theme.card, in: .rect(cornerRadius: 18))
            .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(Theme.border) }
            .contentShape(.rect(cornerRadius: 18))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

struct Stroll: Equatable {
    var from: CGFloat
    var to: CGFloat
    var since: Date

    private var length: Double { min(0.8, 0.18 + abs(to - from) / 620) }

    func place(_ passed: Double) -> CGFloat { from + (to - from) * Motion.smooth(passed / length) }
    func walking(_ passed: Double) -> Bool { from != to && passed < length }
}

struct BookHero: View {
    @State private var opened = Date.now
    @State private var width: CGFloat = 0
    @State private var pointed: Note?
    @State private var since = Date.distantPast
    @State private var stroll = Stroll(from: 62, to: 62, since: .distantPast)
    let notes: [Note]
    let lit: Set<String>?
    let open: (Note) -> Void

    var body: some View {
        let plan = BookPlan(notes: notes, width: width)
        Diorama(height: plan.height, length: 1.9, wake: Wake(pointed: pointed?.path, plan: plan, lit: lit)) { beat in
            let passed = beat.since(stroll.since)
            let spot = min(stroll.place(passed), max(62, width - 62))
            let room = max(110, min(340, (spot > width / 2 ? spot : width - spot) - 60))
            ZStack(alignment: .topLeading) {
                BookScene(
                    time: beat.time, plan: plan, pointed: pointed?.path, near: beat.since(since), age: beat.since(opened), lit: lit,
                    spot: spot, walking: stroll.walking(passed), heading: stroll.to < stroll.from ? -1 : 1
                )
                words
                    .frame(maxWidth: room, alignment: spot > width / 2 ? .trailing : .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .offset(x: spot > width / 2 ? spot - 44 - room : spot + 44, y: 26)
            }
        } front: {
            ZStack(alignment: .topLeading) {
                Color.clear
                ForEach(plan.books, id: \.note.path) { book in
                    let hole = plan.nooks[book.nook].frame
                    Button { open(book.note) } label: { Color.clear.contentShape(.rect) }
                        .buttonStyle(.plain)
                        .frame(width: book.box.width + 1, height: hole.height)
                        .offset(x: book.box.minX, y: hole.minY)
                }
            }
            .contentShape(.rect)
            .onContinuousHover { phase in
                if case .active(let point) = phase { look(at: plan.book(at: point)) } else { pointed = nil }
            }
        }
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("A bookcase with \(notes.count) notes. The list on the left opens them.")
    }

    private struct Wake: Equatable {
        let pointed: String?
        let plan: BookPlan
        let lit: Set<String>?
    }

    private func look(at book: BookPlan.Book?) {
        guard book?.note != pointed else { return }
        pointed = book?.note
        guard let book else { return }
        since = .now
        let here = stroll.place(Date.now.timeIntervalSince(stroll.since))
        stroll = Stroll(from: here, to: min(max(62, book.box.midX), max(62, width - 62)), since: .now)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(pointed?.name ?? (notes.isEmpty ? "Nothing to read yet" : notes.count == 1 ? "One note" : "\(notes.count) notes"))
                .font(.system(size: 17, weight: .semibold))
                .lineLimit(1)
            Text(pointed.map { $0.folder.isEmpty ? "Loose note" : $0.folder } ?? (notes.isEmpty ? "bax puts decisions and fixes here" : "Newest first"))
                .font(Theme.small)
                .foregroundStyle(Theme.muted)
                .lineLimit(1)
                .truncationMode(pointed == nil ? .tail : .head)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 9)
        .background(Theme.raised, in: .rect(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.border) }
    }
}

struct BookScene: View {
    private static let wood = Color(light: 0xC08A55, dark: 0x8A6039)
    private static let woodLight = Color(light: 0xD7A673, dark: 0xA5764A)
    private static let front = Color(light: 0x7A5029, dark: 0x5A3A1E)
    private static let hollow = Color(light: 0x5A3C22, dark: 0x2E1F13)

    let time: Double
    let plan: BookPlan
    let pointed: String?
    let near: Double
    let age: Double
    let lit: Set<String>?
    let spot: CGFloat
    let walking: Bool
    let heading: CGFloat

    var body: some View {
        SwiftUI.Canvas { context, size in
            guard plan.frame.width > 80 else { return }
            context.fill(Path(CGRect(x: 0, y: size.height - 20, width: size.width, height: 20)), with: .color(Theme.raised))
            context.fill(Path(plan.frame.insetBy(dx: -3, dy: -3)), with: .color(Theme.ghostLine))
            context.fill(Path(plan.frame), with: .color(Self.wood))
            context.fill(Path(CGRect(x: plan.frame.minX, y: plan.frame.minY, width: plan.frame.width, height: 3)), with: .color(Self.woodLight))
            for nook in plan.nooks {
                context.fill(Path(nook.frame), with: .color(Self.hollow))
                context.fill(Path(nook.board), with: .color(Self.front))
                context.fill(Path(CGRect(x: nook.board.minX, y: nook.board.minY, width: nook.board.width, height: 2)), with: .color(Self.woodLight))
                label(context, nook)
            }
            for (at, nook) in plan.nooks.enumerated() {
                context.drawLayer { layer in
                    layer.clip(to: Path(nook.frame))
                    for book in plan.books where book.nook == at { draw(layer, book) }
                }
            }
            let step = walking ? abs(sin(time * 17)) * 4 : 0
            let landed = age < 1.2 ? Motion.bounce(age - 0.55, height: 9, beat: 0.3) : 0
            Motion.ghost(
                context, feet: CGPoint(x: spot, y: plan.frame.minY - 3 - step - landed), pixel: 4, mood: pointed != nil && !walking && near < 1.4 ? .happy : .idle,
                gaze: CGSize(width: walking ? heading : 0, height: pointed == nil ? 0 : 1), time: time
            )
        }
        .accessibilityHidden(true)
    }

    private func label(_ context: GraphicsContext, _ nook: BookPlan.Nook) {
        let count = context.resolve(Text("\(nook.count)").font(.system(size: 11.5).monospacedDigit()).foregroundStyle(.white.opacity(0.8)))
        let wide = count.measure(in: nook.board.size).width
        context.draw(count, at: CGPoint(x: nook.board.maxX - 8, y: nook.board.midY + 1), anchor: .trailing)
        let name = Text(nook.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
        context.draw(name, in: CGRect(x: nook.board.minX + 8, y: nook.board.minY + 5, width: max(0, nook.board.width - wide - 24), height: 16))
    }

    private func draw(_ context: GraphicsContext, _ book: BookPlan.Book) {
        let after = age - 0.15 - Double(book.nook) * 0.09 - Double(book.order) * 0.022
        guard after > 0 else { return }
        var context = context
        let drop = -(1 - Motion.smooth(after / 0.3)) * 90 - Motion.bounce(after - 0.3, height: 6, beat: 0.16)
        let lift = pointed == book.note.path ? -14 * Motion.spring(near) : 0
        if let lit, !lit.contains(book.note.path) { context.opacity = 0.2 }
        Self.book(context, book.box.offsetBy(dx: 0, dy: drop + lift), color: Theme.series(book.nook), seed: Tint.number(book.note.path))
    }

    static func book(_ context: GraphicsContext, _ box: CGRect, color: Color, seed: Int) {
        let tone = color.mix(with: .black, by: [0.12, 0.24, 0.02, 0.32][seed / 3 % 4])
        context.fill(Path(box), with: .color(Theme.ghostLine))
        let face = CGRect(x: box.minX + 1.5, y: box.minY + 1.5, width: box.width - 3, height: box.height - 1.5)
        context.fill(Path(face), with: .color(tone))
        context.fill(Path(CGRect(x: face.minX, y: face.minY, width: 2.5, height: face.height)), with: .color(tone.mix(with: .white, by: 0.28)))
        let paper = Color.white.opacity(0.82)
        switch seed / 13 % 3 {
        case 0:
            for y in [face.minY + 8, face.minY + 13] { context.fill(Path(CGRect(x: face.minX, y: y, width: face.width, height: 2)), with: .color(paper)) }
        case 1:
            context.fill(Path(CGRect(x: face.midX - 3, y: face.minY + 9, width: 6, height: 18)), with: .color(paper))
        default:
            for y in [face.minY + 7, face.maxY - 10] { context.fill(Path(CGRect(x: face.minX, y: y, width: face.width, height: 3)), with: .color(paper)) }
        }
    }
}
