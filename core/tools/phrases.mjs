// Inputs for parse.json and split.json.
const lines = s => s.trim().split('\n').map(x => x.trim()).filter(Boolean)

export const phrases = {
  ist: lines(`
    submit DL assignment tomorrow 6pm high #college
    buy milk and eggs
    buy high chair
    Call mum
    Buy milk.
    call mum today
    pay rent tonight
    call mum at 8
    call mum at six
    gym tomorrow at 6
    gym tomorrow at 8
    lunch at 1 with Raj
    call Raj at 9:30
    call Raj 6:30 pm
    call Raj 6.30 p.m.
    call Raj at six thirty
    meeting 18:00
    standup 06:30
    report by friday
    report by friday at 6pm
    report due tomorrow
    deadline friday: tax form
    submit till monday 5pm
    submit form before 12 jan
    submit form 12/1
    submit form on 12/1/2028
    submit form 31/2
    add 1/2 cup sugar
    24/7 support contract
    Trip 2027-02-03
    renew passport in 3 days
    renew visa in 2 months
    check oven in 30 min
    call back in 2 hours
    exam day after tomorrow at 9
    dentist day after at 5
    gym friday
    gym sunday
    review next monday
    review next friday
    dentist on monday morning at 8
    buy sun cream
    movie sat 7pm
    party 31 dec 8pm
    book flight for 5 jan
    May 5 trip
    birthday 29 feb
    meet on the 5th
    visit on the 1st floor
    tomorrow's agenda
    compare today and tomorrow
    lunch at noon
    buy midnight snack
    submit by midnight
    walk tomorrow evening
    call mum in the morning
    read in the evening
    quarter past six tea
    call mum 9am today
    call mum 9am
    at 6 call mum tomorrow
    arrive at 5 star hotel
    meeting 3 to 4 pm
    meeting 3-4pm tomorrow
    buy 10-15 apples
    read for 30 min
    gym 45m tomorrow 7am
    study 1.5 hours
    study 1h30m at 5pm
    read for half an hour
    remind 1 hour before
    urgent call bank
    call bank urgent
    call bank high priority
    send important email to Raj
    not urgent cleaning
    call bank !
    call bank!
    gym every day 7am
    every morning meditate
    every monday team sync at 10am
    review every monday, wed and fri
    standup on weekdays at 10am
    read daily news
    water plants daily
    pay rent every month on 1
    pay rent every month on the 31st
    pay rent monthly
    clean room every 2 weeks
    drink water every 2 hours
    submit timesheet every friday by 6pm
    buy shoes #shopping #sale
    fix issue #42
    tomorrow 6pm
    start essay tomorrow due friday 5pm
    finish essay tomorrow by 6pm
    kal gym
    aaj shaam 6 baje chai
    kal subah 7 baje running
    kal raat ko dawai lena
    parso exam
    raat 10 baje dawai lena
    raat 2 baje flight
    dopahar 1 baje lunch
    Raj ko 6 baje call karna
    chhe baje call karna
    6 baje tak report bhejna
    kal shaam 6 baje tak report bhejna
    kal tak form bharna
    kal se pehle form bharna
    somvar ko dentist
    agle somvar dentist
    saade 6 baje walk
    paune 7 baje walk
    dedh baje lunch
    meeting 5 se 6 baje
    kal ki meeting
    3 din baad call
    ek ghante baad call
    aadha ghanta walk
    pay fees 5 tarikh
    bill bharna zaroori hai
    roz subah 7 baje walk
    har somvar yoga
    har mahine 5 tarikh ko rent dena
    कल शाम 6 बजे माँ को कॉल करना
    आज रात ८ बजे दवाई लेना
    परसों तक फॉर्म भरना
    सोमवार को मीटिंग
    साढ़े छह बजे चाय
    5 जनवरी को यात्रा
    आधा घंटा पढ़ना
    हर दिन सुबह 7 बजे योग
    रोज़ दवाई लेना
    ज़रूरी बिल भरना
    🎂 cake tomorrow 5pm #घर
  `),
  istNight: lines(`
    call mum at 8
    call mum today at 6
    call mum tonight
    read in the evening
    call mum 10pm
    take medicine every day at 9pm
    raat 12 baje call
    kal 6 baje gym
  `),
  istLate: lines(`
    gym today
    pay bill 31 dec
    call mum at 7
    kal gym
  `),
  nySpring: lines(`
    check laundry in 1 hour
    call Sam in 2 hours
    call Sam at 2:30am
    call Sam tomorrow 2:30am
    dentist in 3 days
  `),
  nyAutumn: lines(`
    check laundry in 30 min
    check laundry in 1 hour
    call Sam at 1:45am
    pay rent every month on 1
  `),
}

// Tapping a chip away parses again with those words ignored.
export const ignoring = [
  ['submit report tomorrow 6pm high', ['tomorrow 6pm']],
  ['submit report tomorrow 6pm high', ['high']],
  ['call mum at 6 tomorrow', ['at 6 tomorrow']],
  ['buy shoes #sale friday', ['#sale']],
]

export const voice = {
  ist: lines(`
    Submit the DL assignment at six, call Mum at eight tonight, and book a badminton court.
    Kal 6 baje slides bhejna aur Mum ko call karna.
    kal 6 baje slides bhejna aur 8 baje Mum ko call karna
    Tomorrow at 5 gym class and at 8 call Raj
    Tomorrow, call mum and buy milk
    call mum tomorrow, email Raj at 5, buy milk
    buy milk and eggs
    buy milk, eggs and bread
    buy milk, eggs and call mum
    buy milk and eggs tomorrow
    buy milk and water bottles
    buy milk and water the plants
    Buy milk, tomorrow 6pm
    call mum at 6 and dad at 8
    dentist at 5 and buy milk
    meeting with Raj and Simran at 5
    clean and mop the floor
    write the report and send it
    gym every monday, wed and fri
    email Raj then call Simran
    sign the form, scan the form, and then email Raj at 5pm
    Buy milk. Call Raj. High priority.
    Call Dr. Mehta and pay the bill
    kal doodh aur bread lana
    doodh lana aur mummy ko call karna
    report bhejna phir bill bharna
    phir se call karna
    दूध लाना और माँ को कॉल करना
    कल 6 बजे रिपोर्ट भेजना, फिर 8 बजे खाना
    Kal gym jana hai aur parso exam hai
    call mum
  `),
  nySpring: lines(`
    call Sam at 2:30am and email Lee at 9am
  `),
}
