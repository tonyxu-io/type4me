import Foundation

/// Slips and misspellings so common that they need no dictionary, and count
/// even where it takes them for a word or a name. None is a word people write.
enum Misspellings {
    static func right(for letters: String) -> String? { table[letters] }

    static let table: [String: String] = {
        var table: [String: String] = [:]
        for line in lines.split(separator: "\n") {
            let parts = line.split(separator: ":")
            for wrong in parts[1].split(separator: " ") { table[String(wrong)] = parts[0].trimmingCharacters(in: .whitespaces) }
        }
        return table
    }()

    private static let lines = """
    the: teh hte
    that: taht thta
    this: thsi tihs
    they: tehy
    their: thier
    there: tehre
    then: tehn
    and: adn
    with: wiht wtih
    what: waht
    when: wehn
    which: wich whcih wihch
    whether: wether
    would: woudl
    could: coudl
    should: shoudl
    just: jsut
    have: ahve
    from: fomr
    your: yoru
    about: abotu
    people: peopel poeple
    because: becuase becasue beacuse becouse
    a lot: alot
    address: adress addres
    addresses: adresses
    receive: recieve receve
    received: recieved
    receiving: recieving
    receipt: reciept
    believe: beleive belive
    achieve: acheive
    friend: freind
    friends: freinds
    piece: peice
    weird: wierd
    foreign: foriegn
    separate: seperate
    separately: seperately
    definitely: definately definitly definetly defiantely
    until: untill
    tomorrow: tommorow tommorrow tomorow
    beginning: begining
    coming: comming
    writing: writting
    truly: truely
    finally: finaly
    really: realy
    probably: probaly probally
    basically: basicly
    immediately: immediatly
    completely: completly
    especially: especialy
    unfortunately: unfortunatly
    occasion: ocassion occassion
    occasionally: occasionaly
    occurred: occured
    occurrence: occurence
    preferred: prefered
    referred: refered
    happened: happend
    tried: tryed
    necessary: neccessary necesary neccesary
    accommodate: accomodate
    accommodation: accomodation
    recommend: reccomend recomend reccommend
    recommended: recomended reccomended
    recommendation: recomendation reccomendation
    disappoint: dissapoint
    disappointed: dissapointed
    disappear: dissapear
    embarrass: embarass
    embarrassed: embarassed
    embarrassing: embarassing
    success: sucess succes
    successful: succesful successfull sucessful
    successfully: succesfully sucessfully
    business: buisness bussiness
    environment: enviroment
    government: goverment
    knowledge: knowlege
    restaurant: restaraunt resturant
    schedule: shedule
    calendar: calender
    colleague: collegue
    colleagues: collegues
    committee: commitee comittee
    conscious: concious
    existence: existance
    experience: experiance
    explanation: explaination
    familiar: familar
    grammar: grammer
    guarantee: garantee gaurantee
    independent: independant
    interesting: intresting
    language: langauge
    library: libary
    license: lisence
    maintenance: maintainance maintenence
    message: mesage
    misspell: mispell
    noticeable: noticable
    parallel: paralel
    possession: posession
    possible: possable
    pronunciation: pronounciation
    question: quesiton
    relevant: relevent
    remember: rember remeber
    response: reponse
    responsible: responsable
    sentence: sentance
    similar: similiar
    sincerely: sincerly
    something: somthing
    strength: strenght
    surprise: suprise
    thanks: thnaks
    vacuum: vaccum
    argument: arguement
    apologize: appologize
    available: availible avaliable availble
    category: catagory
    development: developement
    different: diffrent
    February: febuary
    Wednesday: wensday wendesday
    """
}
