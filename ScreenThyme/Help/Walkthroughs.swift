import Foundation
import ThymeCore

/// Each screen's tour (the "i" beside its bug button; `Walkthrough.swift`). Targets are the names its screen marks; a step
/// whose target isn't on screen shows as a card in the middle. "More help" on the card opens the written help (`ScreenHelp`).
enum Walkthroughs {
    typealias Step = WalkthroughStep

    // MARK: The parent's Kids screen and a kid's page

    static func kids(hasKids: Bool) -> [WalkthroughStep] {
        var steps = [
            Step("Kids", hasKids
                 ? "A card for each kid: what they're using now, what's left of today's limits and the policy that's on. This tour shows what each part does; ✕ ends it any time."
                 : "A card for each kid shows here once their phone joins the family. Invite them from the gear › Settings. ✕ ends this tour any time."),
        ]
        if hasKids {
            steps += [
                Step("The phone", "How long ago the phone was last heard from, and its battery. Green waves mean it's talking to this phone directly. An orange triangle means something needs you: tap it to see what.", target: "kids.status"),
                Step("Today", "The ring fills as the limit for all apps is used, with the time left in the middle. A mark on it is the limit's goal. Without such a limit it shows the day's total.", target: "kids.ring"),
                Step("Now and the last hour", "The app in use now, or the last one used and when. Below it, the time used in the last hour and the apps with the most of it, or today's when the phone wasn't used in that hour.", target: "kids.use"),
                Step("Other limits", "What's left of the kid's other limits, the least time left first. Time they approved for themselves shows here too.", target: "kids.limits", onlyIfShown: true),
                Step("Policies", "The policy that's on, until when, and what's next. The buttons are the family's favorite policies: tap one to apply it for a while in place of the schedule, or the one that's on to change or end it.", target: "kids.policies"),
                Step("A kid's page", "Tap anywhere else on a card for that kid's day: requests, limits, timeline and more."),
            ]
        }
        steps += [
            Step("Menu", "Alerts, Places and Settings, as tabs along the bottom. The Kids tab there brings you back here.", target: Step.bar("Menu")),
            Step("New alerts", "Shows while there's something new in Alerts, with how many. Tap it to go there.", target: Step.bar("Alerts"), onlyIfShown: true),
            Step("Warnings and syncing", "A triangle: iCloud can't be reached, or a family phone runs an older build. A spinner: a long sync is under way. Tap it to see which.", target: "kids.notices", onlyIfShown: true),
        ]
        return steps
    }

    /// `hasPlaces`: the kid's phone shares where it is, so the page has the Where section.
    static func kidDay(isToday: Bool, hasPlaces: Bool) -> [WalkthroughStep] {
        var steps = [
            Step("A kid's page", "One kid's day. The arrows go a day back or on; tap the name to pick a day.", target: "kidDay.day"),
            Step("Requests", "What your kid is asking for: Approve gives the time they asked for, Change another amount. Below, each approval of the day. Tap one to read it, or to change or end it while it runs.", target: "kidDay.requests", onlyIfShown: true),
        ]
        if isToday {
            steps += [
                Step("Policies", "The policy that's on and what's next: tap that line for the Schedule. The buttons are the family's favorites: tap one to apply it for a while in place of the schedule, or the one that's on to change or end it.", target: "kidDay.policies"),
                Step("Now", "The app in use now, or the last one used: tap it for its details. At the right, when the phone was last heard from, its battery, and a triangle when something needs you.", target: "kidDay.now"),
            ]
        }
        steps += [
            Step("Limits", "The ring is the limit for all apps, or the day's total without one. Beside it, the other limits with the least time left. A mark is a limit's goal. Tap here for Screen Time, to change them.", target: "kidDay.limits"),
            Step("Timeline", "The day from left to right: the policy that applied, where the phone was if it shares that, and how much of each hour it was in use. Tap it for the Day timeline.", target: "kidDay.timeline"),
            Step("Apps", "Each app and website, most used first, with when and how long. An hourglass marks one blocked now: indigo for Downtime, orange for a limit used up. Tap one for its details.", target: "kidDay.apps", onlyIfShown: true),
            Step("Totals", "Apple's count adds up every app's time. Phone in use is how long the phone itself was in use. Uncounted apps are left out of the day's total.", target: "kidDay.totals"),
            Step("Schedule", "The day's scheduled policies, with their times and whether each applied. Tap Schedule to change them.", target: "kidDay.schedule"),
            Step("The day, other ways", "The day as a calendar, by category, by pickups and notifications, and every change to this kid's Screen Time.", target: "kidDay.more"),
            Step("When", "The average use in each hour of the week, over the time you pick. Tap a square for its numbers.", target: "kidDay.when"),
        ]
        if hasPlaces {
            steps.append(Step("Where", "The day's use by where the phone was. Places come from Wife360.", target: "kidDay.where"))
        }
        steps.append(Step("Rules and health", "This kid's Screen Time and schedule, how their phone is doing, and the alerts you get about them.", target: "kidDay.health"))
        return steps
    }

    static func alerts(_ part: AlertFeedKind) -> [WalkthroughStep] {
        var steps = [
            Step("Alerts", "What's new about your kids, in five parts. A red number is how many are new since you last looked at that part.", target: "alerts.chips"),
        ]
        if part != .bugs {
            steps.append(Step("Kid", "Show every kid, or only one.", target: "alerts.kid"))
        }
        steps += [
            Step("Edits", "Each change a parent made to a kid's Screen Time, with who made it."),
            Step("Requests", "Kids asking for more time: answer here. Below them, time that's running now, which you can end, and what was answered."),
            Step("Alerts and New", "Alerts are what the rules you set up flagged. New lists each app and website a kid used for the first time. Add rules in Settings › Kids › the kid."),
            Step("Bugs", "The family's bug reports and the replies to them. Report one with the ladybug on any screen."),
        ]
        return steps
    }

    static func places(hasKids: Bool) -> [WalkthroughStep] {
        var steps = [
            Step("Time range", "Which days' visits the map and the lists below count.", target: "places.range"),
            Step("Map", "Blue circles are the family's places. Orange ones are spots where a kid's phone stayed that no place covers, with the number of visits. Tap one to see its visits.", target: "places.map"),
        ]
        if hasKids { steps.append(Step("Kid", "Show every kid's visits, or only one's.", target: "places.kid")) }
        steps += [
            Step("Places", "The family's places, with how many visits each had. They come from Wife360: add or change them there.", target: "places.list"),
            Step("Not named yet", "Spots visited that aren't places. To name one, add it in Wife360.", target: "places.spots"),
        ]
        return steps
    }

    static func locationDay(hasTimes: Bool) -> [WalkthroughStep] {
        var steps = [
            Step("One location", "The day, and how long apps were used while the phone was here.", target: "locationDay.total"),
            Step("Apps and websites", "What was used here, and for how long. Tap one for its details.", target: "locationDay.apps"),
        ]
        if hasTimes {
            steps.append(Step("Times there", "When the phone arrived and left.", target: "locationDay.times"))
        }
        return steps
    }

    static func rawLocation(hasVisits: Bool, hasStays: Bool) -> [WalkthroughStep] {
        var steps = [
            Step("Raw location", "Everything the kid's phone said about where it was, for checking the location numbers. Go a day back or on here.", target: "rawLocation.day"),
        ]
        if hasVisits {
            steps.append(Step("Map", "The day's visits, numbered in order. Each circle is as wide as iOS was unsure. Blue ones are the family's places.", target: "rawLocation.map"))
        }
        if hasStays {
            steps.append(Step("Stays", "What ScreenThyme made of the visits: where the phone was, and from when to when.", target: "rawLocation.stays"))
        }
        steps.append(Step("Events", "Each report from iOS, newest first. The time after + is how late it reached ScreenThyme.", target: "rawLocation.events"))
        return steps
    }

    // MARK: Parent settings

    static func parentSettings(hasPhones: Bool) -> [WalkthroughStep] {
        var steps = [
            Step("Kids", "Each kid's rules and how their phone is doing: a green check, or an orange triangle when something needs you. Tap one for Screen Time, the schedule, health and alerts.", target: "settings.kids"),
            Step("Policies", "The family's policies: which categories are allowed, and how much of the time a phone can be used. Star one to have it as a button on each kid's card.", target: "settings.policies"),
            Step("Categories and names", "Move apps and websites to other categories, add your own, and give apps a shorter name or another icon, for every kid.", target: "settings.categories"),
            Step("Parents", "Tap yours for your name, notifications and permissions on this phone. The other parent's shows how their phone is doing.", target: "settings.parents"),
            Step("Family", "Invite the other parent or a kid, and set where bug reports go.", target: "settings.family"),
        ]
        if hasPhones {
            steps.append(Step("Phones", "Which build of ScreenThyme each family phone runs, and which are behind.", target: "settings.phones"))
        }
        return steps
    }

    static let kidSettings = [
        Step("Rules", "Screen Time holds this kid's Downtime, limits and lists. Schedule says which policy applies when.", target: "kidSettings.rules"),
        Step("Health", "Whether this kid's phone is reporting as it should: anything wrong in orange, then when it was last heard from and its battery.", target: "kidSettings.health"),
        Step("Look closer", "Ping now asks the phone for a sign of life. Below it is what the phone sent: apps seen, raw usage, and how its apps were matched to Apple's data.", target: "kidSettings.data"),
        Step("Parent controls", "Unlocks the setup and debugging controls on this kid's phone for a while. ScreenThyme must be open there, near this phone.", target: "kidSettings.controls"),
        Step("Battery use", "How much of the kid's battery ScreenThyme itself used today.", target: "kidSettings.energy"),
        Step("Alerts", "What you're told about: use at bedtime or during school, too much use, a new app, or a phone that went quiet. Tap one to change it, swipe left to delete it. Alerts don't block anything.", target: "kidSettings.alerts"),
    ]

    /// `hasDays`: a rule for some hours of the day, with its days.
    static func ruleEditor(hasDays: Bool) -> [WalkthroughStep] {
        var steps = [
            Step("On or off", "Turn the alert off to keep it for later without being told.", target: "rule.enabled"),
            Step("When it alerts you", "What sets this alert off. It only tells you; it doesn't block anything.", target: "rule.when"),
        ]
        if hasDays { steps.append(Step("Days", "The days it applies. With none chosen, it's every day.", target: "rule.days")) }
        steps.append(Step("Save", "Save asks for Face ID, then sends the alert to the kid's phone. Cancel leaves it as it was."))
        return steps
    }

    static let appsSeen = [
        Step("Apps seen", "Every app, website and category Apple's data named on this kid's phone, then the ones from the app scan, which Downtime and limits need."),
        Step("An app", "Its name, with Apple's identifier below. Tap it for its use, limits and requests.", target: "appsSeen.first"),
    ]

    static let myPhone = [
        Step("Your name", "What your kids call you. It shows on their phones when you answer a request.", target: "myPhone.name"),
        Step("Nearby", "When this phone last synced, and which kids' phones it's talking to directly, with no internet needed.", target: "myPhone.nearby"),
        Step("Notifications", "Allow notifications, check this phone's permissions, or re-install the subscriptions if alerts stop arriving.", target: "myPhone.notifications"),
        Step("Development", "Single-phone test mode is for development only. Leave it off on your family's phones."),
    ]

    static let parentPhone = [
        Step("Health", "How the other parent's phone is doing, as it last told the family: when it synced, its battery and whether its notifications are on.", target: "parentPhone.health"),
        Step("Phone", "Its version of ScreenThyme and its model. Its settings can only be changed on that phone.", target: "parentPhone.phone"),
    ]

    static let bugReports = [
        Step("Where reports go", "The private GitHub repository the family's bug reports are filed in, and the token phones use to file them.", target: "bugReports.github"),
        Step("Save", "Saves both for every family phone, after Face ID. Until they're set, reports wait on each phone.", target: "bugReports.save"),
    ]

    static let appNames = [
        Step("App names and icons", "Every kid's apps and websites, the ones you've changed first. Search for one by name."),
        Step("An app", "Tap it to give it a shorter name, a picture of your own or another category, on every phone.", target: "appNames.first"),
    ]

    static let categories = [
        Step("Range and kid", "Which days' use to add up, and for every kid or one.", target: "categories.filters"),
        Step("A category", "Its use, most used first. Tap it to see its apps and websites; tap one of those to move it to another category, for every kid. Rename is at the end of its list.", target: "categories.first"),
        Step("Hidden", "For ads, trackers and sign-in pages: what's in Hidden is left out of every list and total."),
        Step("Add a category", "One of your own. Move apps into it, then use it in Downtime, limits and policies like Apple's.", target: Step.bar("Add category")),
    ]

    static func matches(hasUnmatched: Bool) -> [WalkthroughStep] {
        var steps = [
            Step("Matched", "Above, what the kid's phone calls it. Below, what it was matched to in Apple's usage data. Limits need both.", target: "matches.matched"),
        ]
        if hasUnmatched {
            steps.append(Step("Not matched yet", "The kid's phone tries these again whenever ScreenThyme opens there, and in the background.", target: "matches.unmatched"))
        }
        return steps
    }

    // MARK: A kid's Screen Time

    static func policy(hasTemporary: Bool) -> [WalkthroughStep] {
        var steps = [
            Step("Enforce", "Turns all of this kid's Screen Time rules on or off. Don't set up Apple's Screen Time for them too: it would take their usage data back.", target: "policy.enforce"),
            Step("Downtime", "Times when the whole phone, or some apps, are blocked. Tap one to change it, swipe left to delete it.", target: "policy.downtime"),
            Step("App Limits", "How long apps can be used each day before they're blocked. Extra time given today shows under each. Tap one to change it, swipe left to delete it.", target: "policy.limits"),
            Step("Limit warnings", "Tells the kid when this much of a limit is used, so its end isn't a surprise.", target: "policy.warnings"),
            Step("Self-approval", "Whether the kid can approve their own request when no parent answers, and how long they must wait first. You're told at once.", target: "policy.selfApproval"),
        ]
        if hasTemporary {
            steps.append(Step("Temporary changes", "Changes saved for some days only, and when each changes back by itself.", target: "policy.temporary"))
        }
        steps += [
            Step("Lists", "Always Allowed works during Downtime and past limits. Uncounted ones are also left out of the day's total. Blocked never opens. You can add lists of your own to use in the rest.", target: "policy.lists"),
            Step("Content & Privacy", "What can be installed and bought, age ratings, websites, and settings to lock.", target: "policy.content"),
            Step("Change history", "Every change to these rules, with who made it.", target: "policy.history"),
            Step("Saving", "Nothing changes on the kid's phone until you tap Save, which shows once you've changed something. Revert drops your changes."),
        ]
        return steps
    }

    static let savePolicy = [
        Step("How long", "Permanent stays until someone changes it. Temporary changes back by itself after the days you choose.", target: "savePolicy.keep"),
        Step("Changes", "What you're about to save.", target: "savePolicy.changes"),
        Step("Save", "Asks for Face ID, then sends the changes to the kid's phone. Cancel goes back with your changes kept."),
    ]

    static let downtimeEditor = [
        Step("Name and times", "What the block page calls it, and when it starts and ends. It can run past midnight.", target: "downtime.times"),
        Step("What it blocks", "The whole phone, but for Always Allowed apps, or only the apps you choose.", target: "downtime.blocks"),
        Step("Days", "The days it starts on. With none chosen, it's every day.", target: "downtime.days"),
        Step("Done", "Goes back to Screen Time, where Save sends it to the kid's phone."),
    ]

    static func limitEditor(hasHistory: Bool) -> [WalkthroughStep] {
        var steps = [
            Step("Name and time", "What the limit is called, whether it's on, and how long its apps can be used each day, all together.", target: "limit.time"),
            Step("Other days", "Give a day of the week its own time. Swipe one left to make it the same as the rest again.", target: "limit.days"),
            Step("Adaptive goal", "With a goal, the limit goes down after a day over the goal, and back up after a day within it.", target: "limit.goal"),
        ]
        if hasHistory {
            steps.append(Step("Goal history", "The days judged so far: met or missed, and what each did to the limit.", target: "goal.history"))
        }
        steps += [
            Step("What it counts", "Everything, or only the apps, websites, categories and lists you choose.", target: "limit.apps"),
            Step("Done", "Goes back to Screen Time, where Save sends it to the kid's phone."),
        ]
        return steps
    }

    static let groupEditor = [
        Step("Name", "What you'll choose it by in Downtime, limits and the other lists.", target: "group.name"),
        Step("Included", "The apps, websites and categories in the list. A change here changes everything that uses the list.", target: "group.items"),
        Step("Done", "Goes back to Screen Time, where Save sends it to the kid's phone."),
    ]

    /// `sharesList`: one of the lists the family's kids share, with other kids to change it for.
    static func itemSelection(sharesList: Bool) -> [WalkthroughStep] {
        var steps: [WalkthroughStep] = []
        if sharesList {
            steps.append(Step("Other kids too", "While this is on, each tick and untick changes the other kids' lists as well.", target: "select.everyone"))
        }
        steps += [
            Step("Choose", "Tap one to tick or untick it. A category covers all of its apps and websites.", target: "select.items"),
            Step("Search", "Type a name in the search field to find an app or website. The back button keeps what you've ticked."),
        ]
        return steps
    }

    /// `hasOthers`: other kids' lists hold something this one doesn't.
    static func selectedItems(canEdit: Bool, sharesList: Bool, hasOthers: Bool) -> [WalkthroughStep] {
        var steps = [
            Step("On this list", canEdit ? "Its apps, websites, categories and lists. Swipe one left to remove it."
                 : "Its apps, websites and categories. Tap an app for its details.", target: "selected.items"),
        ]
        if sharesList {
            steps.append(Step("Orange rows", "Orange marks what isn't the same on the other kids' lists. Swipe right to add it for them, left to remove it here or for everyone."))
        }
        if hasOthers {
            steps.append(Step("Only on the others'", "What the other kids' lists have and this one doesn't. Swipe right to add it here, left to take it off theirs.", target: "selected.others"))
        }
        if canEdit {
            steps.append(Step("Edit", "Opens everything there is to choose from. Your changes wait for Save on the Screen Time screen.", target: Step.bar("Edit")))
        }
        return steps
    }

    static let contentPrivacy = [
        Step("App Store", "Whether apps can be installed, deleted or paid for, and up to which age rating.", target: "content.appStore"),
        Step("Media", "Explicit music and books, and the highest ratings for movies and TV shows.", target: "content.media"),
        Step("Web", "Every website, all but adult ones, or only the ones you list.", target: "content.web"),
        Step("Other", "Siri, multiplayer games and Game Center friends.", target: "content.other"),
        Step("Changes", "Keeps these iOS settings from being changed on the kid's phone. Automatic date and time stops the clock being used to get around Downtime.", target: "content.changes"),
        Step("Saving", "Go back to Screen Time and tap Save to send these to the kid's phone."),
    ]

    static let websiteList = [
        Step("Websites", "The websites on this list. Swipe one left to remove it."),
        Step("Add a website", "Type its address, like example.com, then Add.", target: "domains.add"),
    ]

    static let inAppSites = [
        Step("Websites inside apps", "Some apps show their own web pages, which can be blocked even when the app isn't. The websites listed for an app are allowed wherever it is."),
        Step("An app", "The websites it opens. Tap it to choose them, swipe left to delete it.", target: "inAppSites.first", onlyIfShown: true),
        Step("Add app", "Choose the app first, then tap it here to choose its websites.", target: "inAppSites.add"),
    ]

    static let changeHistory = [
        Step("Change history", "Everything that changed what this kid's phone enforces, oldest first: parents' changes, temporary ones changing back, and answers to requests."),
        Step("A change", "What changed, who changed it and when. The latest also says whether it has reached the kid's phone.", target: "history.last"),
    ]

    // MARK: Schedule and policies

    static func schedule(hasNow: Bool) -> [WalkthroughStep] {
        var steps: [WalkthroughStep] = []
        if hasNow {
            steps.append(Step("Now", "The one in effect, by the saved schedule and where the phone was last seen.", target: "schedule.now"))
        }
        steps += [
            Step("Default", "The policy this kid follows outside every scheduled one.", target: "schedule.default"),
            Step("Scheduled policies", "Each applies at its own times, and only at its place if it has one. Where times overlap, the higher one wins. Tap one to change it, swipe left to delete it.", target: "schedule.modes"),
            Step("Reorder", "Drag them into order: the highest wins.", target: Step.bar("Reorder", "Done"), onlyIfShown: true),
            Step("Change history", "Every change to this kid's rules, with who made it.", target: "schedule.history"),
            Step("Saving", "Nothing changes on the kid's phone until you tap Save, which shows once you've changed something."),
        ]
        return steps
    }

    static let modeEditor = [
        Step("Name", "What it's called on both your phones, like Homework or Skiing.", target: "mode.name"),
        Step("Times", "When it applies. Add as many times as you need, each with its own days.", target: "mode.times"),
        Step("Where", "Anywhere, or only while the phone is at or near one of the family's places.", target: "mode.where"),
        Step("Policy", "What it allows, from the family's policies in Settings › Policies.", target: "mode.policy"),
        Step("Done", "Goes back to the Schedule, where Save sends it to the kid's phone."),
    ]

    static let modeTime = [
        Step("From and until", "When it starts and ends. It can run past midnight.", target: "modeTime.times"),
        Step("Days", "The days it starts on. With none chosen, it's every day.", target: "modeTime.days"),
    ]

    static let policyOverride = [
        Step("How long", "For some time from now, until a time of day, or until you end it. Until then this policy replaces the kid's schedule.", target: "override.length"),
        Step("Apply", "Asks for Face ID, then sends it to the kid's phone. Your kid can't end it; any parent can, from the Kids screen."),
    ]

    static let familyPolicies = [
        Step("Policies", "Each says how much of the time a phone can be used and which categories are allowed. They're for the whole family: a kid's schedule chooses among them."),
        Step("A policy", "What it limits and prohibits. A star marks a favorite. Tap it to change it, swipe left to delete it.", target: "policies.first", onlyIfShown: true),
        Step("Add a policy", "Makes a new one that allows everything, for you to change.", target: Step.bar("Add policy")),
    ]

    static let familyPolicy = [
        Step("Name", "What it's called in schedules and on its button.", target: "familyPolicy.name"),
        Step("Favorite", "Puts a button for it on each kid's card, to apply it for a while. Its color is the button's.", target: "familyPolicy.favorite"),
        Step("Utilization", "How much of the time the phone can be used. At 75% of any hour, 45 minutes of use means a 15 minute break.", target: "familyPolicy.utilization"),
        Step("Categories", "Allow or prohibit each one. Below its name are the apps your kids use most in it. Always Allowed apps work even in a prohibited category.", target: "familyPolicy.categories"),
        Step("Used by", "The schedules that use this policy. Tap one to open it.", target: "familyPolicy.users"),
        Step("Saving", "Each change here is saved at once, after Face ID, and reaches every kid whose schedule uses this policy."),
    ]

    // MARK: On parents' phones and kids'

    static let timeline = [
        Step("Day", "Go a day back or on.", target: "timeline.day"),
        Step("How sure the times are", "The line beside the hours. Green: placed to about a minute. Gray: idle. Red: the phone didn't check in, so times are a guess. Yellow: check-ins came all at once.", target: "timeline.legend"),
        Step("The day", "Each block is a stretch of use of one app. Tap it for its exact times. Labels at the right are events, such as a limit used up or a request.", target: "timeline.calendar"),
        Step("Zoom", "Make the hours taller or shorter.", target: Step.bar("Zoom out", "Zoom in"), onlyIfShown: true),
        Step("Options", "Show websites, hide use under 2 minutes, and show or hide events.", target: Step.bar("Options"), onlyIfShown: true),
    ]

    static let categoryTime = [
        Step("The day", "Go a day back or on. Below is the day's total, by Apple's count of each app.", target: "categoryTime.day"),
        Step("A category", "The most used first, each bar beside the longest. Tap one to see its apps and websites.", target: "categoryTime.first", onlyIfShown: true),
    ]

    static func pickups(hasReport: Bool) -> [WalkthroughStep] {
        var steps = [
            Step("The day", "Go a day back or on. Below are the day's pickups and notifications, by Apple's count.", target: "pickups.day"),
        ]
        if hasReport {
            steps.append(Step("Apps", "For each app, the pickups that opened it first, then its notifications.", target: "pickups.apps"))
        }
        steps += [
            Step("Pickups by hour", "The average for each hour of the week, over the time you pick. Tap a square for its numbers.", target: "pickups.pickupHours"),
            Step("Notifications by hour", "The same, for notifications.", target: "pickups.notificationHours"),
        ]
        return steps
    }

    static let limitGoal = [
        Step("Today", "The limit as it was set, its goal, and the limit now. A day over the goal lowers it; a day within the goal raises it again.", target: "goal.today"),
        goalDays,
    ]

    static let goalHistory = [goalDays]

    private static let goalDays = Step("Goal history", "The chart shows each day's use against the limit and the goal. Below it, each day: met or missed, and what it did to the limit.", target: "goal.history")

    static let batteryUse = [
        Step("Battery use", "How much battery ScreenThyme itself used on this kid's phone, a day at a time, newest first."),
        Step("A day", "The total, then its two parts: Tracking, which wakes for each minute of use, and the app itself.", target: "battery.first"),
    ]

    static func appDetails(forParent: Bool, isUsed: Bool, hasPlaces: Bool, canHide: Bool) -> [WalkthroughStep] {
        var steps = [
            Step("The app", forParent
                 ? "Whether it's blocked right now, and its category: tap that to move it, for every kid. The pencil changes its name and icon."
                 : "Whether it's blocked right now, and its category.", target: "app.summary"),
            Step("Use", "How long it was used, by Apple's count, today and over the last month. Raw usage lists every report.", target: "app.use"),
        ]
        if hasPlaces { steps.append(Step("Where", "Its use by where the phone was, today or over the last 7 days.", target: "app.where")) }
        if isUsed { steps.append(Step("When", "Its average use in each hour of the week. Tap a square for its numbers.", target: "app.when")) }
        steps += [
            Step("Lists", "The lists it's on, such as Always Allowed or Blocked, and through which category.", target: "app.lists"),
            Step("Downtime", "The Downtime that blocks it, and when.", target: "app.downtime"),
            Step("Limits", "The limits that count it, with what's used of each today. One with a goal opens its history.", target: "app.limits"),
            Step("More time", "Requests for more time on it in the last 30 days, and their answers.", target: "app.requests"),
            Step("About", "What the app or website is, from the App Store or its home page.", target: "app.about"),
        ]
        if canHide {
            steps.append(Step("Hide or show", "Hiding is for ads, trackers and sign-in pages: it leaves every list and total, for every kid.", target: "app.hide"))
        }
        if forParent {
            steps.append(Step("Edit Screen Time", "Opens this kid's Downtime, limits and lists.", target: "app.edit"))
        }
        return steps
    }

    // MARK: The first launch and the kid's phone

    static let welcome = [
        Step("Welcome", "ScreenThyme shows parents which apps their kids use, and when. First, say whose phone this is."),
        Step("A parent's phone", "Shows each kid's use, and sets their Downtime and limits.", target: "welcome.parent"),
        Step("A kid's phone", "Type the kid's name first. A parent then approves Screen Time access on this phone.", target: "welcome.kid"),
        Step("Test mode", "For development only. Leave it off.", target: "welcome.test"),
    ]

    /// `canAsk`: rules apply on this phone, so there's something to ask for.
    static func kidHome(canAsk: Bool, inFamily: Bool) -> [WalkthroughStep] {
        var steps = [
            Step("Screen Time", "What applies right now: Downtime, your limits and how much of each you've used, and which apps are always allowed or blocked. Tap a list to see its apps.", target: "kidHome.screenTime"),
        ]
        if canAsk {
            steps.append(Step("Asking", "Ask your parents for more time while something is blocked, or to always allow an app. Their answer shows up here.", target: "kidHome.ask"))
        }
        steps += [
            Step("Your use", "How long you've used each app, when, and by category. It's what your parents see.", target: "kidHome.apps"),
            Step("Report a problem", "Something not working right? Tell us here, with screenshots if they help.", target: "kidHome.report"),
            Step("Status", "Whether this phone is sharing its use, and when it last did.", target: "kidHome.status"),
            Step("One more minute", "How long that button on a block page lets an app through without asking. You can use it once a day for each app.", target: "kidHome.minute"),
            Step("For a parent", "Screen Time access needs a parent's approval. Upload now sends the latest use right away.", target: "kidHome.parent"),
        ]
        if !inFamily {
            steps.append(Step("Join the family", "Open the invite link a parent sent, in Messages or Mail.", target: "kidHome.join"))
        }
        steps.append(Step("Parent controls", "Setup and debugging. A parent can unlock them from their own phone, near this one.", target: "kidHome.controls"))
        return steps
    }

    static func kidApps(hasApps: Bool, hasUse: Bool) -> [WalkthroughStep] {
        var steps = [Step("Apps", "The apps and websites you've used on this phone in the last 30 days.")]
        if hasUse {
            steps.append(Step("When", "Your average use in each hour of the week, over the time you pick. Tap a square for its numbers.", target: "kidApps.when"))
        }
        if hasApps {
            steps.append(Step("An app", "Today's use at the right, the last 30 days' under its name. Tap it for its limits, Downtime and more.", target: "kidApps.first"))
        }
        return steps
    }

    static func askForTime(isBlocked: Bool, isSent: Bool) -> [WalkthroughStep] {
        var steps = [Step("App", "The app you want more time on. If it isn't the right one, choose it here.", target: "ask.app")]
        if isSent {
            steps.append(Step("Your request", "Your parents' answer shows here. You can close this screen: it shows on the first screen too.", target: "ask.request"))
        } else if isBlocked {
            steps += [
                Step("How much more time", "Choose an amount with − and +, or ask for the rest.", target: "ask.time"),
                Step("Note", "Say why, if you like. It helps your parents decide.", target: "ask.note"),
                Step("Send", "Sends it to your parents' phones.", target: "ask.send"),
            ]
        }
        return steps
    }

    static func askAlwaysAllow(isChosen: Bool, isSent: Bool) -> [WalkthroughStep] {
        var steps = [
            Step("App", "The app you'd like to be always allowed: it would work during Downtime and not count toward limits.", target: "alwaysAllow.app"),
        ]
        if isSent {
            steps.append(Step("Your request", "Your parents' answer shows here, and on the first screen.", target: "alwaysAllow.request"))
        } else if isChosen {
            steps += [
                Step("Note", "Say why, if you like. It helps your parents decide.", target: "alwaysAllow.note"),
                Step("Send", "Sends it to your parents' phones.", target: "alwaysAllow.send"),
            ]
        }
        return steps
    }

    static let selfApprove = [
        Step("Emergencies only", "For when you really need it now and no parent can answer. Your parents are told right away.", target: "selfApprove.when"),
        Step("What you'd approve", "The time you asked for.", target: "selfApprove.request"),
        Step("Your reason", "Why it can't wait. Your parents will read it.", target: "selfApprove.reason"),
        Step("Approve", "Works once you've written a reason, and asks if you're sure.", target: "selfApprove.approve"),
    ]

    // MARK: Test and Debug screens

    static let testMode = [
        Step("Role", "Makes this phone act as a kid's or a parent's, and picks the kind of Screen Time approval.", target: "testMode.role"),
        Step("Kid identity", "Which test kid this phone uploads as. Switching stops monitoring until you start it again.", target: "testMode.kid"),
        Step("Replay tool", "Plays back a recorded or made-up day for a test kid.", target: "testMode.replay"),
    ]

    static let replay = [
        Step("Source", "The day to play back: a made-up one, this phone's own, or a trace file.", target: "replay.source"),
        Step("Target", "Which day and kid it's replayed as, how fast, and whether it's sent to iCloud or stays on this phone.", target: "replay.target"),
        Step("Replay", "Starts it, then shows how far it is and what it sent.", target: "replay.run"),
    ]

    static let rawUsage = [
        Step("Day", "Go a day back or on.", target: "rawUsage.day"),
        Step("A report", "Each section is one fetch of Apple's numbers. A row is what that app or website gained since the fetch before.", target: "rawUsage.first", onlyIfShown: true),
    ]

    static func permissions(hasKids: Bool) -> [WalkthroughStep] {
        var steps = [
            Step("This phone", "What ScreenThyme needs from iOS here, why, and whether it's on. Turn one back on in iOS Settings, with the button at the end.", target: "permissions.phone"),
        ]
        if hasKids {
            steps.append(Step("A kid's phone", "The same for each kid, as their phone last reported it.", target: "permissions.kid"))
        }
        steps.append(Step("Not used", "What ScreenThyme doesn't ask for on this phone, and why.", target: "permissions.unused"))
        return steps
    }

    static func cloudRecords(isScanned: Bool) -> [WalkthroughStep] {
        var steps = [
            Step("Scan", "Reads the family's whole iCloud zone and counts its records. It changes nothing.", target: "cloudRecords.scan"),
        ]
        if isScanned {
            steps += [
                Step("By kid", "How many records each kid has, and how big they are.", target: "cloudRecords.kids"),
                Step("By record type", "The same by type, for everyone or the kid chosen above. By age is below.", target: "cloudRecords.types"),
            ]
        }
        return steps
    }

    static let dataAccess = [
        Step("Authorization", "What iOS says about access to Apple's usage data, and a button to ask for it again.", target: "dataAccess.authorization"),
        Step("Fetch", "Reads Apple's usage data or its list of apps. What comes back shows under Results.", target: "dataAccess.fetch"),
    ]

    static let familyDataSpike = [
        Step("Fetch", "Asks Apple for each list, and logs how long it took.", target: "familyData.fetch"),
        Step("Test shield", "Tap an item below to block it as a test. This button removes the block.", target: "familyData.shield"),
    ]

    static let kidDebug = [
        Step("Day", "The day everything below is about.", target: "debug.day"),
        Step("Wake alarm", "The Screen Time alarm that wakes ScreenThyme for each minute of use. Stop monitoring ends all capture until it's registered again.", target: "debug.alarm"),
        Step("As parents see it", "The day put together from this phone's own data.", target: "debug.today"),
        Step("Apple's lists", "When this phone last read Apple's lists of apps and websites, which Downtime and limits need.", target: "debug.inventory"),
        Step("Apple", "Tests of Apple's data, and its own numbers to compare with.", target: "debug.apple"),
        Step("Upload", "How many records wait to be sent, and a button to send them now.", target: "debug.upload"),
        Step("Journal", "Exports the day to replay it elsewhere. Every wake is listed below.", target: "debug.journal"),
    ]

    static let debugDayTimeline = [
        Step("Day timeline", "The day as a calendar, from this phone's own data. Each block is a stretch of use of one app: tap it for its exact times."),
    ]

    static let appleNumbers = [
        Step("Apple's numbers", "Apple's own totals for the day, drawn by its report on this phone, to compare with ScreenThyme's. They can't leave the phone."),
    ]

    static let placesTest = [
        Step("Watch places", "Turns this phone's location reports on or off.", target: "placesTest.watch"),
        Step("Places", "The family's places from Wife360, and which of them this phone is watching.", target: "placesTest.places"),
        Step("Today by place", "Today's use, by where the phone was. Tap one for its apps.", target: "placesTest.today"),
        Step("Events", "What iOS reported today. The time after + is how late it came.", target: "placesTest.events"),
    ]
}
