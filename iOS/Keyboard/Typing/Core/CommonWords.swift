import Foundation

/// The words that most of what people type is made of. They tell what was
/// likely meant by letters that are no word; words that aren't here are found
/// through the system's dictionary and count as less likely.
enum CommonWords {
    /// Roughly the most common first.
    static let most = words("""
    the be to of and a in that have i it for not on with he as you do at this but his by from they we say her she or an will my one all would there their what
    so up out if about who get which go me when make can like time no just him know take people into year your good some could them see other than then now look
    only come its over think also back after use two how our work first well way even new want because any these give day most us is are was were been has had did
    does said got going am too very much more really still thanks thank yes yeah okay ok hey hello hi please sorry here why where let need should tomorrow today
    tonight home off down last long great little own right big left old same again never always before
    """)

    static let many = words("""
    able above accept access accident account across act action active activity actually add address admit adult advice affect afford afraid afternoon against age
    agency ago agree agreement ahead air airport alarm album allow almost alone along already alright although amazing amount and angry animal announce another answer
    anybody anymore anyone anything anyway anywhere apart apartment app apple application apply appointment appreciate approach approve april area argue argument arm
    around arrange arrive art article artist ask asleep assume attack attempt attend attention august aunt author available average avoid awake award aware away
    awesome awful baby bad bag ball band bank bar base basic basically basket bath bathroom battery beach bear beat beautiful became become bed bedroom beer began
    begin beginning behavior behind believe belong below benefit beside best better between beyond bike bill bird birth birthday bit bite black blame blood blow blue
    board boat body book boring born boss both bother bottle bottom bought bowl box boy brain branch brand bread break breakfast breath breathe bridge brief bright
    bring broke broken brother brought brown budget bug build building built burn bus business busy button buy cake calendar call calm came camera camp cancel cancer
    candidate cannot car card care career careful carefully carry case cash cat catch cause celebrate cell center central century certain certainly chain chair chance
    change channel chapter character charge charger chat cheap check cheese chef chicken child children chocolate choice choose church circle city claim class
    classic clean clear clearly click client climate climb clock close clothes cloud club coach coast coat code coffee cold collect college color comfortable
    comment common communicate community company compare competition complain complete completely computer concern concert condition conference confident confirm
    confused congratulations connect connection consider contact contain content continue contract control conversation convince cook cookie cool copy corner correct
    cost couch cough count country couple course cousin cover crazy cream create credit cross crowd cry culture cup current currently cut cute cycle dad daily
    damage dance danger dangerous dark data date daughter dead deal dear death debate december decide decision deep definitely degree delay delete delicious deliver
    delivery dentist depend describe deserve design desk despite destroy detail develop development device did die diet difference different difficult dinner direct
    direction directly director dirty disappear discount discover discuss discussion disease dish distance doctor document dog dollar done door double doubt download
    draft draw dream dress drink drive driver drop drove drug dry due during dust duty each ear earlier early earn earth easier easily east easy eat economy edge
    edit education effect effort egg eight either electric elevator else email emergency emotional employee empty end energy engine english enjoy enough enter entire
    entrance environment equal error escape especially evening event eventually ever every everybody everyone everything everywhere evidence exact exactly exam example
    excellent except excited exciting excuse exercise exist exit expect expensive experience expert explain express extra extremely eye face fact factory fail fair
    fall false familiar family famous fan fancy far farm fashion fast fat father fault favor favorite fear feature february feed feedback feel feeling fell felt
    female fever few field fight figure file fill film final finally financial find fine finger finish fire fish fit five fix flat flight floor flower fly focus
    folder follow food foot football foreign forever forget forgive forgot form former forward found four frame free freedom fresh friday fridge friend friendly
    front fruit full fun funny furniture future game garage garden gas gate gave general generally gentle gift girl glad glass goal god gone goodbye government grab
    grade grandma grandpa grass green grew grocery ground group grow growth guard guess guest guide guitar gun guy gym hair half hall hand handle hang happen happy
    hard hardly hat hate head headache health healthy hear heard heart heat heavy height held help herself hide high highly hill himself history hit hold hole
    holiday honest honestly hope hopefully horrible horse hospital hot hotel hour house however huge human hundred hungry hurry hurt husband ice idea identify ignore
    image imagine immediately important impossible improve include including income increase incredible indeed independent individual industry information inside install
    instead insurance interest interested interesting international internet interview introduce invest invite involve island issue item itself jacket january job join
    joke journey joy judge juice july jump june keep kept key keyboard kid kill kind king kitchen knee knew knife knock knowledge lady lake land language laptop large
    late lately later laugh laundry law lawyer lay lazy lead leader learn least leave lecture leg legal lemon lend less lesson letter level library lie life lift
    light likely limit line link list listen literally live local location lock lonely looking lose lost lot loud love lovely low luck lucky lunch machine mad made
    magazine mail main maintain major male man manage manager many map march mark market married marry match material matter may maybe meal mean meaning meant measure
    meat media medical medicine meet meeting member memory men mention menu mess message met metal method middle midnight might mile milk million mind mine minute
    mirror miss missing mistake mix model modern mom moment monday money monitor month mood moon morning mother mountain mouse mouth move movie music must myself name
    narrow nation national natural nature near nearly necessary neck negative neighbor neither nervous network news next nice night nine nobody noise none noon nor
    normal normally north nose note nothing notice november number nurse object obvious obviously october offer office officer official often oil once onion online
    open operation opinion opportunity opposite option orange order organization original others otherwise ourselves outside oven owner pack package page paid pain
    paint pair pants paper parent park parking part particular particularly partner party pass passport password past path patient pattern pay payment peace pen
    pencil per percent perfect perfectly perform performance perhaps period permission person personal phone photo physical piano pick picture pie piece pillow pink
    pizza place plan plane plant plastic plate play player pleasure plenty pocket point police policy polite political pool poor popular population position positive
    possible possibly post potential pound power practice prefer prepare present president press pressure pretty prevent previous price print private probably problem
    process produce product professional professor profile program progress project promise proof proper protect proud prove provide public pull purchase purple
    purpose push put quality quarter queen question quick quickly quiet quit quite race radio rain raise ran random range rate rather reach read ready real realize
    reason receive recent recently recipe recognize recommend record recover red reduce refund refuse regular relate relationship relax release remain remember
    remind remote remove rent repair repeat replace reply report request require research reserve respect respond response responsible rest restaurant result return
    review rice rich ride ring rise risk river road rock role roll roof room roommate round route rule run rush sad safe safety salad salary sale salt sandwich
    saturday sauce save saw scared schedule school science score screen screenshot sea search season seat second secret section security seem seen select sell send
    sense sent sentence separate september series serious seriously serve service session set settle seven several shake shall shape share sharp ship shirt shoe shoes
    shop shopping short shot shoulder shout show shower shut shy sick side sign signal silent silly silver similar simple simply since sing single sister sit site
    situation six size skill skin skip sky sleep slept slow slowly small smart smell smile smoke smooth snack snow social society soft software solution solve somebody
    somehow someone something sometimes somewhere son song soon sore sort sound soup south space speak special specific speech speed spell spend spent spoke sport
    spot spread spring square staff stage stairs stand star start state station stay steal step stick stomach stone stood stop store storm story straight strange
    stranger street stress strong struggle student study stuff stupid style subject success successful such sudden suddenly sugar suggest suggestion suit summer sun
    sunday sunny super supermarket support suppose sure surgery surprise sweet swim switch system table talk tall taste taught tax taxi tea teach teacher team
    technology teeth telephone television tell temperature ten tennis terrible test text themselves theory therefore thick thin thing third thirsty those though
    thought thousand threat three threw through throughout throw thursday thus ticket tie tiny tip tired title together toilet told tomato tone tongue took tool
    tooth top total totally touch tough tour toward towel town toy track trade tradition traffic train training translate translation trash travel treat tree trip
    trouble truck true truly trust truth try tuesday turn twelve twenty twice type typical ugly umbrella uncle under understand understood unfortunately unique
    university unless until update upon upset upstairs urgent used useful user usual usually vacation valley valuable value various vegetable version video view
    village visit voice wait wake walk wall wallet war warm warning wash waste watch water weak wear weather website wedding wednesday week weekend weight weird
    welcome went west wet whatever wheel whenever whether while white whole whom whose wide wife wild willing win wind window wine winter wish within without woke
    woman women won wonder wonderful wood word worker world worried worry worse worst worth wow write writer writing written wrong wrote yard yellow yesterday yet
    young yours yourself zero
    """)

    /// Written on purpose, though few dictionaries have them.
    private static let casual = words("""
    lol lmao omg btw idk tbh imo imho fyi asap brb ttyl nvm rn irl dm dms ur u ya yo yep nope nah yup yay aww haha hahaha hmm umm ugh oops gonna wanna gotta kinda
    sorta dunno lemme gimme cuz bc pls plz thx ty np wtf bro sis bruh fam lit vibe vibes selfie emoji wifi app apps api apis url urls http https www html css json xml
    sql ios macos linux repo repos config admin login logout async param params init func enum struct dev devs prod env auth regex localhost npm git gif png jpg pdf
    csv mp3 mp4 usb gps ceo cto faq diy eta ootd tldr meme memes blog vlog podcast hashtag spam cafe latte boba ramen sushi tofu kimchi
    iphone ipad imac ipados icloud airpods macbook wechat whatsapp venmo docker gmail google facebook instagram twitter telegram snapchat
    tiktok youtube netflix spotify uber lyft amazon ebay paypal tesla nike adidas costco walmart ikea samsung xiaomi huawei nvidia intel
    newyork losangeles sanfrancisco seattle boston chicago london paris tokyo beijing shanghai shenzhen guangzhou taipei
    matcha dimsum pho taco burrito mocha yeet goated emojis
    """)

    private static let all: [String: Double] = Dictionary(
        many.map { ($0, 1.5) } + most.map { ($0, 0) } + Contractions.certain.keys.map { ($0, 1.5) }, uniquingKeysWith: min
    )
    private static let known = Set(casual)

    /// Each with what it costs to be less than one of the most common.
    static let costs: [(letters: [UInt8], cost: Double)] = all.filter { $0.key.count > 2 }.sorted { ($0.value, $0.key) < ($1.value, $1.key) }.map { (Array($0.key.utf8), $0.value) }

    static func isKnown(_ word: String) -> Bool { all[word] != nil || known.contains(word) }
    static func isMostCommon(_ word: some StringProtocol) -> Bool { all[String(word)] == 0 }

    /// How unlike the common words any three letters in a row are, to tell
    /// what is worth looking up first.
    static func oddity(_ letters: [UInt8]) -> Double {
        triples(letters).reduce(0) { $0 + 1 / Double(1 + usual[$1, default: 0]) }
    }

    private static let usual = Dictionary(costs.flatMap { triples($0.letters) }.map { ($0, 1) }, uniquingKeysWith: +)

    private static func triples(_ letters: [UInt8]) -> [UInt32] {
        let all = [0] + letters + [0]
        return all.indices.dropLast(2).map { place in all[place..<place + 3].reduce(0) { $0 << 8 | UInt32($1) } }
    }

    /// friends or stopped, for friend and stop.
    static func isInflected(_ letters: [UInt8]) -> Bool {
        let word = String(decoding: letters, as: UTF8.self)
        for (ending, others) in endings where word.hasSuffix(ending) {
            let stem = String(word.dropLast(ending.count))
            if others.contains(where: { all[stem + $0] != nil }) { return true }
            if ending != "s", ending != "ly", let last = stem.last, stem.dropLast().last == last, all[String(stem.dropLast())] != nil { return true }
        }
        return false
    }

    private static let endings = [("s", [""]), ("es", [""]), ("ies", ["y"]), ("ed", ["", "e"]), ("ied", ["y"]), ("ing", ["", "e"]), ("er", ["", "e"]), ("est", ["", "e"]), ("ly", ["", "le"]), ("ily", ["y"])]

    private static func words(_ text: String) -> [String] { text.split(whereSeparator: \.isWhitespace).map(String.init) }
}
