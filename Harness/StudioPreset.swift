import Foundation

/// A ready-made start in the Studio: a few short fields instead of a blank
/// box, a fixed tone, and a job for every line. Small models write much
/// better when they are told what each line is for than when they must work
/// out the shape from one free sentence (a 2B model turned a dog video into a
/// furniture ad). Presets give structure, never example sentences: Bonsai
/// copies example text word for word.
public struct StudioPreset: Identifiable, Equatable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case image, video, carousel
    }

    public struct Field: Equatable, Sendable {
        public let id: String
        public let label: String
        public let placeholder: String
        public let required: Bool

        public init(_ id: String, _ label: String, _ placeholder: String, required: Bool = true) {
            self.id = id; self.label = label; self.placeholder = placeholder; self.required = required
        }
    }

    public let id: String
    public let kind: Kind
    public let title: String
    /// SF Symbol name.
    public let symbol: String
    public let summary: String
    public let fields: [Field]
    /// The sentence the fields fill. `{id}` is a field; a part in `[…]` is
    /// left out when any field in it is empty.
    public let template: String
    /// Videos and carousels: the tone the model keeps, and the job of the
    /// first line, the middle lines and the last line.
    public let tone: String
    public let opening: String
    public let middle: String
    public let closing: String
    /// Images: the style that suits it best ("photo", "illustration", …), if any.
    public let imageStyle: String?
    /// Videos: motion graphics suit it better than the photo zoom.
    public let motionGraphics: Bool
    /// What photos to pick, shown under the preset.
    public let photoHint: String

    init(id: String, kind: Kind, title: String, symbol: String, summary: String, fields: [Field], template: String,
         tone: String = "", opening: String = "", middle: String = "", closing: String = "",
         imageStyle: String? = nil, motionGraphics: Bool = false, photoHint: String = "") {
        self.id = id; self.kind = kind; self.title = title; self.symbol = symbol; self.summary = summary
        self.fields = fields; self.template = template; self.tone = tone
        self.opening = opening; self.middle = middle; self.closing = closing
        self.imageStyle = imageStyle; self.motionGraphics = motionGraphics; self.photoHint = photoHint
    }

    /// Longest text one field takes.
    public static let maxFieldCharacters = 120

    /// Most characters the filled sentence may have: an image prompt is
    /// shorter than a video or carousel brief.
    public var maxBriefCharacters: Int { kind == .image ? ImageRequest.maxPromptCharacters : VideoScript.maxDescriptionCharacters }

    /// The sentence from the user's answers, or nil while a required field is empty.
    public func brief(_ values: [String: String]) -> String? {
        func value(_ id: String) -> String {
            let text = (values[id] ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
                .trimmingCharacters(in: CharacterSet(charactersIn: ".,;: "))
            return String(text.prefix(Self.maxFieldCharacters))
        }
        guard fields.allSatisfy({ !$0.required || !value($0.id).isEmpty }) else { return nil }
        var out = ""
        var optional: String?
        var optionalComplete = true
        var slot: String?
        for character in template {
            if var name = slot {
                if character == "}" {
                    let text = value(name)
                    if optional != nil {
                        optional! += text
                        if text.isEmpty { optionalComplete = false }
                    } else {
                        out += text
                    }
                    slot = nil
                } else {
                    name.append(character); slot = name
                }
                continue
            }
            switch character {
            case "{": slot = ""
            case "[": optional = ""; optionalComplete = true
            case "]":
                if let part = optional, optionalComplete { out += part }
                optional = nil
            default:
                if optional != nil { optional!.append(character) } else { out.append(character) }
            }
        }
        let sentence = out.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !sentence.isEmpty else { return nil }
        return String(sentence.prefix(maxBriefCharacters))
    }

    /// What the model reads after the base instructions: the tone and the
    /// job of each numbered line. Empty for image presets.
    public func guide(lineCount: Int) -> String {
        guard kind != .image, lineCount > 0 else { return "" }
        let noun = kind == .video ? "video" : "carousel"
        var rows = ["This is a \(title.lowercased()) \(noun). Tone: \(tone)."]
        rows.append("Line 1: \(opening)")
        if lineCount >= 3 {
            rows.append(lineCount == 3 ? "Line 2: \(middle)" : "Lines 2 to \(lineCount - 1), one line for each photo: \(middle)")
        }
        if lineCount >= 2 { rows.append("Line \(lineCount): \(closing)") }
        // Step and tip presets made both small models write as many lines as
        // the recipe had steps, not one per photo.
        rows.append("Write exactly \(lineCount) numbered lines, even if the topic has more or fewer steps.")
        return rows.joined(separator: "\n")
    }

    public static func with(id: String?) -> StudioPreset? {
        guard let id else { return nil }
        return all.first { $0.id == id }
    }

    public static func options(_ kind: Kind) -> [StudioPreset] { all.filter { $0.kind == kind } }

    public static let all: [StudioPreset] = videos + carousels + images

    static let videos: [StudioPreset] = [
        StudioPreset(id: "video.pet", kind: .video, title: "Pet moment", symbol: "pawprint.fill",
                     summary: "A funny little story about your pet",
                     fields: [Field("name", "Name", "Ruben"),
                              Field("animal", "Animal", "dog", required: false),
                              Field("what", "What they do", "steals socks and hides them", required: false)],
                     template: "A funny video about {name}[, my {animal}][: {what}].",
                     tone: "playful and warm, like telling a friend about them",
                     opening: "Say the pet's name and tease what they are up to.",
                     middle: "One funny thing they do, like the next beat of a small story.",
                     closing: "A warm or cheeky last word about them.",
                     photoHint: "Pick the photos in the order the story happens."),
        StudioPreset(id: "video.trip", kind: .video, title: "Trip recap", symbol: "airplane",
                     summary: "Where you went and how it felt",
                     fields: [Field("place", "Where", "Porvoo"),
                              Field("who", "With", "my sister", required: false),
                              Field("highlight", "Best part", "the boat ride at sunset", required: false)],
                     template: "A video about our trip to {place}[ with {who}][. The best part: {highlight}].",
                     tone: "warm and vivid",
                     opening: "Say where we went in a way that makes people want to see it.",
                     middle: "One moment from the trip, with something you could hear, taste or feel.",
                     closing: "How it felt to be there, or that we want to go back.",
                     photoHint: "Pick photos from the start of the trip to the end."),
        StudioPreset(id: "video.product", kind: .video, title: "Product showcase", symbol: "bag.fill",
                     summary: "A short promo for something you sell",
                     fields: [Field("product", "Product", "handmade wool socks"),
                              Field("benefit", "Main reason to get it", "they stay warm even when wet"),
                              Field("who", "Made for", "hikers", required: false),
                              Field("cta", "Where to get it", "our shop in Turku", required: false)],
                     template: "A short promo for {product}[, made for {who}]. The main reason to get it: {benefit}.[ Call to action: {cta}.]",
                     tone: "confident and clear, a friendly sales pitch",
                     opening: "A hook: the problem it solves for the buyer.",
                     middle: "One concrete thing from the user's details. Never invent features or prices.",
                     closing: "Tell people what to do next, using the call to action if there is one.",
                     motionGraphics: true,
                     photoHint: "Start with the best photo of the product."),
        StudioPreset(id: "video.howto", kind: .video, title: "How-to", symbol: "list.number",
                     summary: "Show how to do something, step by step",
                     fields: [Field("task", "How to", "repot a houseplant"),
                              Field("tip", "Key tip", "water it the day before", required: false)],
                     template: "A how-to video: how to {task}.[ Key tip: {tip}.]",
                     tone: "clear and encouraging, like a good teacher",
                     opening: "Say what we will do and why it is worth it.",
                     middle: "One step, starting with a verb. The steps follow the photo order.",
                     closing: "Show the result and give one last tip or a word of encouragement.",
                     photoHint: "Pick one photo for each step, in order."),
        StudioPreset(id: "video.celebration", kind: .video, title: "Celebration", symbol: "party.popper.fill",
                     summary: "A birthday, wedding or big day",
                     fields: [Field("who", "Who", "Mia"),
                              Field("occasion", "Occasion", "30th birthday"),
                              Field("message", "Your message", "we love you", required: false)],
                     template: "A video celebrating {who}'s {occasion}.[ Message: {message}.]",
                     tone: "joyful and heartfelt",
                     opening: "Say who we are celebrating and why today is special.",
                     middle: "One memory or thing we love about them.",
                     closing: "A heartfelt wish, using the message if there is one.",
                     photoHint: "Old photos first, newest last, works well.")
    ]

    static let carousels: [StudioPreset] = [
        StudioPreset(id: "carousel.tips", kind: .carousel, title: "Tips", symbol: "lightbulb.fill",
                     summary: "Practical tips, one per slide",
                     fields: [Field("topic", "Topic", "sleeping better"),
                              Field("audience", "For", "new parents", required: false)],
                     template: "A carousel of practical tips about {topic}[ for {audience}].",
                     tone: "helpful and direct",
                     opening: "The cover headline promises what the reader will learn.",
                     middle: "The headline is one tip in a few words; the sentence says why it works.",
                     closing: "The headline sums it up; the sentence asks people to save the post."),
        StudioPreset(id: "carousel.product", kind: .carousel, title: "Product launch", symbol: "sparkles",
                     summary: "Introduce something new",
                     fields: [Field("product", "Product", "our new oat latte"),
                              Field("benefit", "Main reason to get it", "creamy with no dairy"),
                              Field("cta", "Where to get it", "every café in Helsinki", required: false)],
                     template: "A launch carousel for {product}. The main reason to get it: {benefit}.[ Call to action: {cta}.]",
                     tone: "confident and clear, a friendly pitch",
                     opening: "The cover headline names the product; the sentence says the problem it solves.",
                     middle: "The headline names one benefit; the sentence gives a detail from the user. Never invent features or prices.",
                     closing: "The headline says what to do next; the sentence uses the call to action if there is one."),
        StudioPreset(id: "carousel.beforeAfter", kind: .carousel, title: "Before and after", symbol: "arrow.left.arrow.right",
                     summary: "Show a change, from start to finish",
                     fields: [Field("project", "Project", "our kitchen makeover"),
                              Field("change", "What changed", "new paint and open shelves", required: false)],
                     template: "A before and after carousel: {project}.[ What changed: {change}.]",
                     tone: "proud and upbeat",
                     opening: "The cover headline teases the transformation.",
                     middle: "The headline names this stage, from before to after; the sentence says what changed.",
                     closing: "The headline shows off the result; the sentence gives one lesson learned."),
        StudioPreset(id: "carousel.event", kind: .carousel, title: "Event recap", symbol: "calendar",
                     summary: "What happened, for people who missed it",
                     fields: [Field("event", "Event", "the Turku food market"),
                              Field("highlight", "Highlight", "the reindeer burgers", required: false)],
                     template: "A recap carousel of {event}.[ The highlight: {highlight}.]",
                     tone: "lively and friendly",
                     opening: "The cover headline names the event and makes people curious.",
                     middle: "The headline names one moment; the sentence says why it was good.",
                     closing: "The headline thanks people; the sentence invites them to the next one."),
        StudioPreset(id: "carousel.recipe", kind: .carousel, title: "Recipe", symbol: "fork.knife",
                     summary: "A dish, step by step",
                     fields: [Field("dish", "Dish", "salmon soup"),
                              Field("detail", "Good to know", "ready in 30 minutes", required: false)],
                     template: "A recipe carousel for {dish}.[ Good to know: {detail}.]",
                     tone: "cosy and clear",
                     opening: "The cover headline names the dish; the sentence says why it is worth making.",
                     middle: "The headline names one step in two to four words; the sentence says how to do it. Steps follow the photo order.",
                     closing: "The headline says how to serve it; the sentence asks people to save the recipe.")
    ]

    /// Short additions: Stable Diffusion reads about 75 words of a prompt.
    static let images: [StudioPreset] = [
        StudioPreset(id: "image.product", kind: .image, title: "Product shot", symbol: "shippingbox.fill",
                     summary: "On a clean background",
                     fields: [Field("subject", "Product", "a ceramic coffee mug")],
                     template: "{subject}, product photo on a clean white background, soft studio light, sharp focus",
                     imageStyle: "photo"),
        StudioPreset(id: "image.landscape", kind: .image, title: "Landscape", symbol: "mountain.2.fill",
                     summary: "Wide and golden",
                     fields: [Field("subject", "Place", "a lake in Lapland")],
                     template: "{subject}, wide landscape photo, golden hour light, detailed, high quality",
                     imageStyle: "photo"),
        StudioPreset(id: "image.food", kind: .image, title: "Food", symbol: "fork.knife",
                     summary: "From above, natural light",
                     fields: [Field("subject", "Dish", "a bowl of salmon soup")],
                     template: "{subject}, food photography, top-down view, natural light, appetizing",
                     imageStyle: "photo"),
        StudioPreset(id: "image.animal", kind: .image, title: "Animal portrait", symbol: "pawprint.fill",
                     summary: "Soft background, close up",
                     fields: [Field("subject", "Animal", "a red fox in the snow")],
                     template: "{subject}, animal portrait, soft background blur, natural light, detailed fur",
                     imageStyle: "photo"),
        StudioPreset(id: "image.room", kind: .image, title: "Cosy room", symbol: "sofa.fill",
                     summary: "Warm interior",
                     fields: [Field("subject", "Room", "a reading nook with a window")],
                     template: "{subject}, interior photo, warm lamp light, cosy, wide angle",
                     imageStyle: "photo"),
        StudioPreset(id: "image.sticker", kind: .image, title: "Sticker", symbol: "face.smiling",
                     summary: "Cute and simple",
                     fields: [Field("subject", "Subject", "a happy cactus")],
                     template: "{subject} as a cute sticker, simple shapes, bold outline, white background",
                     imageStyle: "illustration")
    ]
}
