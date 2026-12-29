import BugFilerUI
import Foundation

/// Help for the parent's screens: the Kids screen, the menu's tabs, a kid's day and settings, places, matching and history.
extension ScreenHelp {
    static let kids = ScreenHelp(
        "Kids",
        summary: "A card for each kid: what they're using now, the last hour, what's left of today's limits and the "
            + "policy that's on. Tap a card to open that kid's day.",
        [
            topic(
                "The phone",
                "The circular arrow says how long ago anything was last heard from the phone, used or "
                    + "not: minutes and seconds under an hour, then hours or days (**never** if nothing has been). "
                    + "Green radio waves beside it mean the phone is talking to this one directly.",
                "The battery is the kid's phone's: yellow in Low Power Mode, red at 20% or less.",
                "An **orange triangle** after it means something needs your attention. Tap it to see what: lost Screen "
                    + "Time access, a permission turned off, an older build of ScreenThyme, or a change to Screen Time or "
                    + "more time a parent approved that hasn't reached the phone after 5 minutes. After 15, both "
                    + "parents get a notification. **Rules and health**, from the kid's day, and **Change history** say more."
            ),
            topic(
                "Today",
                "The ring fills as the limit for all apps is used, with the time left in the middle and what's used "
                    + "below. A limit with a **goal** has a mark at it: green up to the goal, yellow past it. Without a "
                    + "goal it's blue, orange near the end and red once used up. With no limit for all apps, it shows "
                    + "the day's total, which leaves out apps you've marked **Uncounted**.",
                "Below are the kid's other limits, the least time left first: three, or more when the card has room. "
                    + "**+2 more** counts the rest, if it fits. **Self-approved more time** "
                    + "shows above them for the rest of the day when your kid gave themselves more time after no parent "
                    + "answered."
            ),
            topic(
                "Now and the last hour",
                "The app the phone is probably on now, and in green for how long; or **Not in use**, with the last "
                    + "app and when. **Probably** before the name and **Now** below mean the phone is in use but its "
                    + "latest app report is a few minutes old.",
                "**Last hour** is the time used in the last 60 minutes, and the apps with the most of it: three, or "
                    + "up to six when the card has room. A few seconds of use shows as **Under 1 min**, and **—** means "
                    + "the phone was used but no app report says for how long. When the phone "
                    + "wasn't used in that time, **Today** shows instead: the day's total, as the ring counts it, and the "
                    + "apps used most today."
            ),
            topic(
                "Policies",
                "The policy that's on, and until when: one from the kid's **Schedule**, a favorite a parent applied, or "
                    + "**Default** outside them all. At the right is what's next: Downtime for the whole phone or a scheduled policy in the "
                    + "next day. A scheduled policy for a place shows here even though it applies only there.",
                "The buttons are the family's favorite policies (star one in **Settings** › **Policies**). Tap one to "
                    + "apply it in place of the schedule: for some time, until a time, or until you end it. The one "
                    + "that's on is filled in: tap it to change when it ends, or end it now. Each asks for Face ID."
            ),
            topic(
                "The gear and the bell",
                "The **gear** opens **Alerts**, **Places** and **Settings**, as tabs along the bottom, where you left "
                    + "off. The **Kids** tab there comes back to this screen.",
                "A **bell** beside it, with a count, means something new is in **Alerts**. Tap it to go there."
            ),
            topic(
                "Beside the question mark",
                "An **orange triangle** means iCloud can't be reached, or a family phone, this one included, runs an "
                    + "older build of ScreenThyme than the newest one on any of them. Tap it to see which.",
                "A **spinner** means ScreenThyme is syncing a lot at once: **Catching up with iCloud**, usually after "
                    + "it wasn't open for a while, when the latest use may be missing until it ends; or **Syncing with "
                    + "iCloud**, when kids or history may be missing and changes wait until it ends. Tap it to see how "
                    + "far it has come. It goes on only while ScreenThyme is open: in the background iOS gives it only moments."
            ),
            topic(
                "Good to know",
                "Kids' phones report within a minute or two of use. This screen refreshes itself every 30 seconds "
                    + "while it's open; pull down to refresh now.",
                "A kid appears once their phone joins the family. Invite them from **Settings**."
            ),
        ]
    )

    static let kidDay = ScreenHelp(
        "A kid's page",
        summary: "One kid's day: what they ask for, what's on and what's left, and when the phone was used on which "
            + "apps. The arrows beside the name go to earlier days; tap the name to pick one.",
        [
            topic(
                "Requests",
                "What your kid is asking for now: **Approve** gives the time they asked for, **Change** another amount, "
                    + "and **Decline** none. Tap the request itself to read all of it.",
                "Below it, a row for each approval of the day: the app, how much more time, who gave it and when. "
                    + "**Self-approved** means your kid gave themselves the time after no parent answered. One that was "
                    + "ended early is crossed out. Tap a row to change or end it while it runs."
            ),
            topic(
                "Policies",
                "Today, the policy that's on and until when, with what's next at the right: tap that line for the "
                    + "**Schedule**.",
                "A button for each of the family's favorite policies (star one in **Settings** › **Policies**). "
                    + "Tap one to apply it to this kid in place of their schedule: **For** some time from now, "
                    + "**Until** a time (tomorrow's, if it's passed today), or **Until I end it**. It asks for Face ID, "
                    + "as any change to your kid's rules does. Each button has the color chosen on its policy's "
                    + "screen; the one that's on is filled in, with a solid star.",
                "While it's on, it says which and until when, and your kid's phone enforces that "
                    + "policy's utilization and prohibited categories, offline too, whatever the schedule says. It "
                    + "reaches the phone with its next check, about a minute while it's used. Your kid can't end it.",
                "Tap the one that's on to see who applied it: **Change** chooses a new end, counted from now; **End now** goes back to the schedule. Tapping "
                    + "another favorite applies that one instead. Each is in the **Change history**."
            ),
            topic(
                "Now and limits",
                "The app the phone is probably on now, or the last one used. At the right: whether the phone is connected "
                    + "nearby, how long ago it was last heard from, its battery, and an orange triangle when something "
                    + "needs attention.",
                "The ring is the limit for all apps, with the time left in the middle; with no such limit, the day's "
                    + "total. Beside it are up to three other limits, the least time left first. A mark is a limit's "
                    + "**goal**: green up to it, yellow past it. Tap them for your kid's Screen Time. On an earlier day "
                    + "they show what was used by its end."
            ),
            topic(
                "Timeline",
                "Everything on one line of hours, from 6 AM (earlier if the phone was used earlier) to midnight; the red "
                    + "line is now. **Policy** is what applied when, and what's scheduled for the rest of the day; the "
                    + "dark stretch is Downtime for the whole phone. **Place** is where the phone was, when it shares "
                    + "its location. The bars are how much of each hour the phone was in use. Tap this part for the "
                    + "**Day timeline**, with each use's times.",
                "Then a row for each app and website, most used first, with when it was used and for how long. A "
                    + "browser's time on a website counts as the website's. **Show more** lists the rest. Tap one for "
                    + "its details.",
                "An hourglass marks an app blocked now: indigo for Downtime, orange for a limit used up (orange wins "
                    + "when an app hit both). On earlier days, orange marks the apps that went over a limit."
            ),
            topic(
                "The totals",
                "**Apps (Apple's count)** adds up each app's time as Apple's Screen Time counts it. **Phone in use** "
                    + "is how long the phone was in use, from its own check-ins every minute of use. Its count can run "
                    + "faster than the clock (an app showing an ad can count about twice), so **Phone in use** never "
                    + "counts more than the time that passed while the phone was in use.",
                "**Uncounted** is time on apps you've chosen to leave out of the day's total. Their time still "
                    + "shows under each app.",
                "**Not used overnight** is the phone's longest rest the night before, from its last use in the evening "
                    + "to its first in the morning. It shows once the phone has been used again."
            ),
            topic(
                "Schedule",
                "The day's scheduled policies from your kid's schedule, in order, with their times and where each applies. Today, "
                    + "the one your kid is in now is marked **Now**. Tap **Schedule** to change it.",
                "One that applies only at a place says whether it did, from where your kid's phone was, as the phone "
                    + "itself works it out: **Applied**, **Applied** with the times it did, or **Didn't apply** and why "
                    + "(not there, a scheduled policy above it, a favorite policy applied in its place, or where the "
                    + "phone was isn't known), dimmed. Today's say so far."
            ),
            topic(
                "When and where",
                "**When** shows the average use in each hour of the week over the last **Week**, **Month** (4 weeks), "
                    + "**Year**, or **All time**: pick one above it, and every screen's heat map uses it. Tap the "
                    + "legend to see what each shade means. When your kid's phone shares its location, "
                    + "each square takes the colour of where most of that hour's use was: the five places with the "
                    + "most use (other locations and while moving count too) get colours, named below it. The rest are "
                    + "grey, and so is an hour whose use is mostly from before the phone shared its location or from "
                    + "a day it didn't. Tap a square for its numbers.",
                "**Where** splits the day's use by place, when your kid's phone shares its location. Places come "
                    + "from **Wife360** › **Places**."
            ),
            topic(
                "More",
                "**Day timeline**, **Time by category** and **Pickups and notifications** show the day other ways. "
                    + "**Change history** lists every change to this kid's Screen Time.",
                "**Rules and health** opens this kid's Screen Time, Schedule, phone health and alert rules."
            ),
        ]
    )

    static let policyOverride = ScreenHelp(
        "Apply a favorite policy",
        summary: "How long this kid follows the favorite policy in place of their schedule.",
        [
            topic(
                "How long",
                "**For** counts from now. **Until** is a time of day: today's, or tomorrow's if it's already passed. "
                    + "**Until I end it** stays on until a parent ends it on the kid's page.",
                "**Apply** asks for Face ID, saves it in the kid's rules and in the **Change history**, and it reaches "
                    + "the kid's phone with its next check, about a minute while it's used. The phone ends it by itself "
                    + "at its end, offline too.",
                "Changing one already on chooses a new end, counted from now."
            ),
            topic(
                "What it does",
                "Until it ends, the kid's phone enforces this policy whatever their schedule says: its utilization "
                    + "(breaks) and its prohibited categories, which only Always Allowed apps, ScreenThyme and Phone get "
                    + "past. The block page names the policy. Your kid can't end it."
            ),
        ]
    )

    static let alerts = ScreenHelp(
        "Alerts",
        summary: "What's happened in the family, in five parts: parents' edits, kids' requests for more time, the "
            + "alerts kids' phones sent, apps and websites kids used for the first time, and bug reports. A number "
            + "on a part counts what's new for you.",
        [
            topic(
                "The five parts",
                "**Edits**: every saved change to a kid's Screen Time, by any parent, newest first, and temporary "
                    + "changes changing back. Under **All**, also each new name or icon a parent gave an app, which "
                    + "covers every kid. A renamed app shows Apple's name after the new one, \"Calculator (Gmail)\". "
                    + "Each kid's full **Change history** is still under Kids.",
                "**Requests**: today's requests waiting for an answer, time running now, and requests already "
                    + "answered, with how. A request no one answered expires at midnight (it isn't declined): the "
                    + "kid's phone stops waiting for its answer.",
                "**Alerts**: what the alerts you set flagged (Settings, then the kid, then **Alerts**), and your "
                    + "kid's phone losing Screen Time access. Tap a website's name in an alert to open it in Safari.",
                "**New**: each app or website a kid used for the first time, from the **New app used** alert: its "
                    + "icon and name, a short summary of what it is, its category, the App Store's age rating (apps "
                    + "only), and the limits that count it. Tap one for its details, as from Kids; a website's "
                    + "details open it in Safari.",
                "**Bugs**: this phone's reports still waiting to be sent, then every family phone's reports with "
                    + "where each stands. Tap one to read it and any replies."
            ),
            topic(
                "What's new",
                "A part's number counts what came in since you last opened that part on this phone. What you did "
                    + "yourself (your edits, your answers, this phone's reports) never counts.",
                "The Alerts tab's badge, and the bell's on the Kids screen, add up all five. New rows have a blue dot until you leave the part.",
                "Each parent's phone keeps its own count."
            ),
            topic(
                "Requests for more time",
                "**Approve** gives the time asked for, **Change** lets you give more or less, and **Decline** says "
                    + "no. A request to always allow an app has **Always allow** and **Decline**.",
                "Approving asks for Face ID, unless it matched since you opened ScreenThyme, so no one else can "
                    + "give time on your phone. Declining doesn't ask.",
                "Your answer reaches your kid's phone through iCloud within a minute or two, or at once when the "
                    + "phones are near each other with ScreenThyme open.",
                "**More time running now**: time given today that may not have run out yet, by a parent or by your "
                    + "kid. **Change** makes it longer or shorter, counted from when it started: less than your kid "
                    + "has used ends it. **End now** blocks it again. Either reaches your kid's phone at its next "
                    + "minute of use, or at once when the phone is nearby. Giving more time asks for Face ID, as "
                    + "approving does. Time that has run past its clock minutes may still be in use, and ScreenThyme can't tell, so its row under "
                    + "**Answered** keeps **Change** and **End now** until midnight. The change history keeps every step.",
                "Orange with **Self-approved, no parent answered**: your kid gave themselves more time because no "
                    + "parent answered."
            ),
            topic(
                "Good to know",
                "Use the **Kid** picker to see one kid only, in every part but Bugs. Pull down to refresh.",
                "To get alerts as banners, tap **Allow notifications** in Settings › You."
            ),
        ]
    )

    static let parentSettings = ScreenHelp(
        "Settings",
        summary: "How each kid's phone and each parent's phone is doing, then the family and each phone's build. "
            + "This phone's own settings are under **You**.",
        [
            topic(
                "Kids",
                "Each kid's row shows their rules (Downtime, limits, Blocked, warnings), then their phone's "
                    + "health.",
                "A green check means all is well. An orange triangle names the problem, like Screen Time access "
                    + "turned off, the phone not reporting, or a low battery. The line also says when the phone was "
                    + "last seen and its battery.",
                "Tap a kid for their Screen Time, Schedule, phone health, parent controls and alert rules."
            ),
            topic(
                "Policies",
                "Named sets of category settings for the whole family, like **School** with Games prohibited. "
                    + "Tap **Policies** to add, rename, edit or delete them. None is applied to a kid yet."
            ),
            topic(
                "Categories",
                "Apple's categories and your own, the same for every kid, with how many there are. Tap "
                    + "**Categories** to move apps and websites between them, rename them, or add and remove your own.",
                "A moved app counts toward its new category's Downtime, limits, Always Allowed and Blocked, for "
                    + "every kid.",
                "**App names and icons** lists every kid's apps and websites: tap one to give it a shorter name or "
                    + "a picture of your own, on every phone and for every kid."
            ),
            topic(
                "Parents",
                "**You** is this phone: when it last synced with iCloud, changes waiting for the internet, and its "
                    + "battery. Tap it for your name, the nearby link, notifications, permissions and test mode.",
                "The other parent's phone shows the same, as it last told the family, once it runs this version. "
                    + "It's orange when it hasn't been seen for a day, is behind on syncing, has notifications off or "
                    + "a low battery. Tap it for the details; its settings are on that phone."
            ),
            topic(
                "Family",
                "**Create family** starts a family on this phone. The other parent opens your invite instead.",
                "**Invite parent or kid** opens Apple's sharing sheet, after Face ID. Invite the other parent and "
                    + "each kid's Apple Account with read/write permission; kids open the link on their own phone.",
                "**Bug reports** sets where reports from the bug button go. **CloudKit records** shows what the "
                    + "family has stored in iCloud."
            ),
            topic(
                "Phones",
                "Each family phone's build of ScreenThyme, newest first: the date and commit of the newest change "
                    + "to main it has, when it was built and when the phone last said. **Older build** marks those "
                    + "behind the newest; **Build unknown** a kid's phone on a build from before builds were reported.",
                "A phone not seen in two weeks is left out of the comparison."
            ),
        ]
    )

    static let familyPolicies = ScreenHelp(
        "Policies",
        summary: "The family's policies: each sets how much of the time a phone can be used, and every category "
            + "to allowed or prohibited. They're for the whole "
            + "family: each of a kid's scheduled policies can use one, and so can the rest of the kid's time, "
            + "**Default** (Settings › Kids › the kid › Schedule).",
        [
            topic(
                "Policies",
                "Each row says the policy's utilization, if it has one, and which categories it prohibits. Tap one "
                    + "to edit it.",
                "**+** adds a policy with no utilization limit, every category allowed. Swipe left on one to delete "
                    + "it."
            ),
            topic(
                "Good to know",
                "Adding, changing or deleting a policy asks for Face ID, unless it matched since you opened "
                    + "ScreenThyme, so no one else can change the rules on your phone.",
                "Policies are saved to iCloud at once and show on the other parent's phone with its next sync.",
                "A kid's phone enforces the policy in effect: its utilization, with breaks, and its prohibited "
                    + "categories, which are blocked."
            ),
        ]
    )

    static let familyPolicy = ScreenHelp(
        "Policy",
        summary: "One of the family's policies: its name, how much of the time a phone can be used, and whether each "
            + "category is allowed or prohibited.",
        [
            topic(
                "Name",
                "Each policy has a name of its own. Type a new one and tap **Done**, or go back, to save it."
            ),
            topic(
                "Favorite",
                "A favorite is a button on each kid's page (**Kids** › the kid), to apply this policy to that kid for a "
                    + "while, until a time or until you end it, in place of their schedule. Favorites have a star in "
                    + "the list of policies.",
                "**Color** is a favorite's own: its button's, its star's in the list, and the policy's name while "
                    + "it's applied, on your phone and the kid's. The first choice, the gray circle, is no color: "
                    + "the button is the app's blue, and the rest orange."
            ),
            topic(
                "Utilization",
                "**Use** is how much of the time the phone can be used, and **Measured over** the stretch of the clock "
                    + "it's counted in. At 75% of any hour, 45 minutes of use in a row means a 15 minute break; 30 "
                    + "minutes, a 10 minute rest and 15 minutes more mean a 5 minute break, since the hour before "
                    + "then had 15 minutes of rest.",
                "The hour is any hour, not the clock's: after a break, use can go on as the oldest use leaves the "
                    + "window, and a break comes once the window is full again.",
                "During a break everything but Always Allowed apps is blocked, and the block page says until when. "
                    + "Always Allowed apps, ScreenThyme and Phone don't count. Your kid can ask for more time or take "
                    + "one more minute, as in Downtime.",
                "Your kid's phone enforces it itself, offline too, whenever this policy is in effect: as its "
                    + "Default, or during a scheduled policy that uses it. **No limit** turns it off. Each change is "
                    + "saved at once and reaches the kid's phone with its next check, about a minute while it's used."
            ),
            topic(
                "Categories",
                "Every one of Apple's categories and the family's own, by the names you gave them. Tap one's setting "
                    + "to choose **Allowed** or **Prohibited**; each change is saved at once.",
                "Under each category are up to three of the apps and websites your kids used most in it in the last "
                    + "7 days, all kids together, with your moves between categories. Hidden apps, and "
                    + "anything used less than a minute, aren't shown; a category nobody used shows none.",
                "Rename categories and add your own in **Settings** › **Categories**. A category added "
                    + "later starts out allowed in every policy.",
                "While this policy is in effect for a kid (as their Default, or during a scheduled policy that uses "
                    + "it), the kid's phone blocks each prohibited category, offline too, except Always Allowed apps, "
                    + "ScreenThyme and Phone. The block page says it isn't allowed and until when. Your kid can ask "
                    + "for more time (or approve their own, if you let them), but can't take one more minute. An "
                    + "approval ends with the scheduled policy it was given in.",
                "A category your kid's phone has never seen has nothing to block yet; its apps are blocked once "
                    + "the phone has seen the category. Your own categories block their apps one by one, which "
                    + "counts toward the 50 apps ScreenThyme can block that way."
            ),
            topic(
                "Face ID",
                "Every change here asks for Face ID first: the name, **Favorite**, **Color**, **Use**, **Measured over**, each category's "
                    + "setting and **Delete policy**. Once it matches, more changes need nothing more until you leave "
                    + "ScreenThyme or lock the phone, so no one else can change the rules on your phone.",
                "If it doesn't match, or you cancel, nothing is saved and the screen shows what was saved before."
            ),
            topic(
                "Used by",
                "Each kid's scheduled policy that uses this policy, and each kid whose **Default** does. Tap one for "
                    + "that kid's Schedule, where they're chosen."
            ),
            topic(
                "Delete policy",
                "Deletes it on every parent's phone. Scheduled policies and Defaults that used it show it as deleted "
                    + "until you choose another."
            ),
        ]
    )

    static let myPhone = ScreenHelp(
        "Your phone",
        summary: "This phone's own settings.",
        [
            topic(
                "Your name",
                "What your kids call you, like Mom or Dad. Their phone shows it when you answer a request for more "
                    + "time, the change history names you by it, and the other parent's Settings names this phone by it."
            ),
            topic(
                "Nearby",
                "**Last synced** is when this phone last fetched the family's changes from iCloud.",
                "**Kids' phones** says which kids' phones are talking to this one directly. With ScreenThyme open "
                    + "on both phones, they swap usage, requests and your answers with no internet needed.",
                "**Waiting for the internet** counts changes made on this phone that reach iCloud once it's back "
                    + "online."
            ),
            topic(
                "Notifications and permissions",
                "**Allow notifications** lets ScreenThyme show alert banners. **Permissions** lists what this phone "
                    + "has allowed, and what each kid's phone last reported.",
                "**Re-install push subscriptions** sets up iCloud's notifications again, if alerts or updates stop "
                    + "arriving."
            ),
            topic(
                "Development",
                "**Single-phone test mode** is for development: one phone can then act as a kid or a parent."
            ),
        ]
    )

    static let parentPhone = ScreenHelp(
        "A parent's phone",
        summary: "The other parent's phone, as it last told the family. It sends this when something changes, and "
            + "every 10 minutes while ScreenThyme is open on it.",
        [
            topic(
                "Health",
                "When it was last seen and last synced with iCloud, changes on it waiting for the internet, its "
                    + "battery and Low Power Mode, whether it shows notifications, and which kids' phones were nearby.",
                "Orange when it hasn't been seen for a day, it hasn't synced with iCloud for half a day (an hour, "
                    + "for this phone), notifications are off, or its battery is low."
            ),
            topic(
                "Phone",
                "Its app version and model. Its settings can only be changed on that phone."
            ),
        ]
    )

    static let kidSettings = ScreenHelp(
        "Rules and health",
        summary: "One kid's Screen Time and schedule, how their phone is doing, the parent controls on it, and the "
            + "rules that alert you about their use.",
        [
            topic(
                "Screen Time and Schedule",
                "**Screen Time** opens the kid's Downtime, limits, Blocked and Always Allowed apps and Content & "
                    + "Privacy.",
                "**Schedule** opens the kid's scheduled policies, like Swimming or Skiing, and shows the one in effect now."
            ),
            topic(
                "Health",
                "**All good** in green, or each problem in orange, like Screen Time access turned off, the phone "
                    + "not reporting, a change that hasn't reached it after 15 minutes, or no places from Wife360 for a "
                    + "day while it watches places (its iCloud account isn't in your Wife360 family, say), so modes "
                    + "tied to a place may not switch on.",
                "**Last heartbeat** is when the phone last checked in; **Last usage event** the last use it "
                    + "reported. **Ping now** asks it to check in at once, though the request may not get through. "
                    + "A heartbeat comes with everything the phone sends, while it's in use every minute or so.",
                "**ScreenThyme last ran** is when the app itself last ran on the phone, opened or in the background. "
                    + "Screen Time access and the settings your kid could turn off are from then, since only the app "
                    + "can read them.",
                "Below that: the phone's battery, with when it was read, those settings, and the app version. "
                    + "**Waiting to upload** is how much use the phone still had to send at its last heartbeat, with "
                    + "when that was; a fresh one brings it up to date.",
                "**Schedules** is **on** when the phone runs exactly the schedules it should: the wake alarm that "
                    + "notices each minute of use, and one for each Downtime and limit. Otherwise it says what's "
                    + "off: the wake alarm stopped, or some missing or extra.",
                "**Seen**, **Raw usage** and **Raw location** show what the phone sent in detail. **Seen** counts "
                    + "each app, website and category in Apple's data once.",
                "The matches rows count the apps, websites and categories from the app scan, and how many of them "
                    + "are matched to one in Apple's data, which is what limits need. The matched count is at most "
                    + "that kind's **Seen** count; ones not matched yet may not be in Apple's data at all."
            ),
            topic(
                "Parent controls on your kid's phone",
                "Setup controls on your kid's phone are locked. With ScreenThyme open on it near this phone, "
                    + "**Unlock for 15 minutes** opens them, after Face ID, and **Lock now** locks them again.",
                "They also lock when ScreenThyme leaves the screen on your kid's phone."
            ),
            topic(
                "Battery use",
                "How much of your kid's battery ScreenThyme's own work used today, as iOS measures it. Screen Time "
                    + "tracking and iCloud transfers that iOS does itself aren't included. **Earlier days** shows "
                    + "past days."
            ),
            topic(
                "Alerts",
                "Alerts notify you when something happens on your kid's phone; they don't block anything. Blocking "
                    + "is under **Screen Time: Downtime, limits, content**.",
                "**Add alert** offers Used at bedtime, Used during school, Daily phone use, Daily app use, Long "
                    + "session, New app used and Phone offline.",
                "Tap an alert to change it, or swipe it left to delete it. **Off** marks an alert that's turned off."
            ),
        ]
    )

    static let ruleEditor = ScreenHelp(
        "Edit an alert",
        summary: "An alert never blocks anything: to block, use Downtime and App Limits in Screen Time. Choose when "
            + "this alert notifies you. Tap **Save** to keep it, or **Cancel** to leave it as it was. Saving, and "
            + "deleting an alert, ask for Face ID, unless it matched since you opened ScreenThyme.",
        [
            topic(
                "Used at bedtime and Used during school",
                "An alert when the phone is used between **Starts** and **Ends**, then again every few minutes "
                    + "while it stays in use (**Alert again every**).",
                "Pick the **Days** it applies to, or none for every day."
            ),
            topic(
                "Use limits",
                "**Daily phone use** and **Daily app use**: an alert once the day's use passes the time you "
                    + "set, for the **Whole phone** or the app you pick under **What**.",
                "**Long session**: an alert when one stretch of use lasts longer than the time you set."
            ),
            topic(
                "Other alerts",
                "**New app used**: an alert the first time an app or website is used on this phone.",
                "**Phone offline**: an alert when the phone sends no report for the hours you set, counted only "
                    + "during waking hours (**Waking from** to **Waking until**)."
            ),
            topic(
                "Good to know",
                "**Enabled** turns the alert off or on without deleting it.",
                "Alerts are checked on your kid's phone at each minute of use, so alerts arrive within a minute or "
                    + "two. **Phone offline** is checked on parents' phones, and sent once a second check about two "
                    + "minutes later still finds the phone silent.",
                "Alerts never block. To block apps, use Downtime and App Limits in Screen Time."
            ),
        ]
    )

    static let appsSeen = ScreenHelp(
        "Apps seen",
        summary: "Every app, website and category in Apple's data from your kid's phone, grouped by kind. The "
            + "counts match the **Seen** row.",
        [
            topic(
                "What you see",
                "Each one's name, with the identifier Apple uses for it underneath (an app's ID or a website's "
                    + "address).",
                "Tap one for its details: its use, lists, limits and requests for more time."
            ),
            topic(
                "From the app scan",
                "The apps, websites and categories the app scan on your kid's phone found, with the token Downtime "
                    + "and limits need. Most are the same as one above, so they aren't counted again; ones not "
                    + "matched yet are in the matches rows.",
                "Ones left over from an earlier scan aren't shown."
            ),
        ]
    )

    static let bugReports = ScreenHelp(
        "Bug reports",
        summary: "Where your family's bug reports go: a GitHub repository, and the token each phone files them with.",
        [
            topic(
                "Setting it up",
                "Enter the repository as **owner/repository** and a GitHub token, then tap **Save**.",
                "Use a private repository, and a fine-grained token for that repository only, with **Issues** set "
                    + "to Read and write.",
                "Also give it **Contents**, Read and write, while any family phone still runs an older ScreenThyme: "
                    + "those builds commit their screenshots under reports/. **On an older build of ScreenThyme**, on "
                    + "the Kids screen, names them.",
                "To change only the repository, leave the token field empty: the saved token is kept.",
                "**Save** asks for Face ID, unless it matched since you opened ScreenThyme."
            ),
            topic(
                "How reports work",
                "The bug at the top right of every screen, on kids' phones and here, files a report with a picture "
                    + "of the screen. It becomes an issue in this repository, with its screenshots attached: only people "
                    + "who can see the repository can see them.",
                "Until this is set up, reports wait on each phone.",
                "Every phone in the family can read the token, so give it access to nothing else."
            ),
        ]
    )

    static let matches = ScreenHelp(
        "Matches",
        summary: "Which of the apps, websites or categories found on your kid's phone have been matched to Apple's "
            + "usage data. Limits count an app's use only once it's matched.",
        [
            topic(
                "What you see",
                "**Matched**: each row shows what your kid's phone calls it, and below, the one in Apple's usage "
                    + "data it was matched to. A wrong match stands out this way.",
                "**Not matched yet**: found on the phone but not matched yet."
            ),
            topic(
                "How matching works",
                "Your kid's phone matches apps, websites and categories by itself, from Apple's list of what's "
                    + "installed, when ScreenThyme opens there and in the background.",
                "One that stays unmatched isn't on that list, usually because it was deleted."
            ),
        ]
    )

    static let categories = ScreenHelp(
        "Categories",
        summary: "Every kid's apps and websites sorted into categories, the same for the whole family, with each "
            + "one's use over the last week, month or year. Move an app to another category to change which "
            + "Downtime and limits cover it.",
        [
            topic(
                "What you see",
                "Each category with its use over the range you pick at the top, all kids together or one kid, most "
                    + "used first. Tap one to see its apps and websites.",
                "**Week**, **Month** and **Year** are the last 7, 30 and 365 days, today included. When this phone "
                    + "has less than that, the heading says the first day it has. **All kids** or one kid's name "
                    + "picks whose use adds up; moving an app still moves it for every kid.",
                "Categories are the family's, not one kid's: each kid's phone sorts apps and websites the same way, "
                    + "so there's one Categories screen, here in **Settings**.",
                "A browser's time on a website counts as the website's. Apps used less than a minute in the range "
                    + "are left out, unless that is all a category of yours has."
            ),
            topic(
                "Moving an app",
                "Tap an app or website, then pick a category under **Move to**. **(Apple's)** marks the category "
                    + "Apple put it in.",
                "The move is saved at once, for every kid, and shows in each kid's change history. Downtime, "
                    + "limits, Always Allowed and Blocked then treat it as that category's.",
                "**Moved from** (orange) marks an app or website that was moved.",
                "**Name and icon…**, in the same menu, gives it a shorter name or a picture of your own, for every "
                    + "kid and on every phone."
            ),
            topic(
                "Your own categories and names",
                "**+** adds a category of your own (\"Music\", say), for every kid. Move apps and websites into it, "
                    + "then pick it in Downtime, limits, Always Allowed and Blocked like one of Apple's.",
                "Open a category and tap **Rename** to give it your own name, for every kid. A renamed one of "
                    + "Apple's shows Apple's name under yours; leave the name empty to go back to Apple's.",
                "**Remove category**, in one of your own, moves its apps back to Apple's categories and takes it out "
                    + "of every rule that names it.",
                "Adding, renaming, removing and moving ask for Face ID, unless it matched since you opened ScreenThyme.",
                "A rule on one of your categories blocks its apps one by one: iOS lets ScreenThyme block at most 50 "
                    + "apps and 50 websites that way, while one of Apple's categories counts as one."
            ),
            topic(
                "Hidden",
                "**Hidden** is a category every family has, for ads, trackers and sign-in pages, listed here like "
                    + "the others with everything in it. Hide one from its details screen, or choose **Hidden** in an "
                    + "app's **Move to** menu here; to show one again, open **Hidden**, tap it and choose **Show in "
                    + "lists**, which moves it back to Apple's category.",
                "Hidden apps and websites are left out of every list on every phone, and their time counts nowhere: "
                    + "not in the day's total, a category's time or a limit.",
                "Like any move, hiding takes it out of its Apple category's Downtime, limits, Always Allowed and "
                    + "Blocked; a whole-phone Downtime still covers it. Hidden starts out allowed in every family "
                    + "policy.",
                "Hidden can't be renamed or removed. Downtime, Blocked and lists can name it; a limit on it never "
                    + "runs out, since its time counts nowhere."
            ),
            topic(
                "Good to know",
                "Categories come from your kids' use: a new one appears once an app in it is used on a kid's phone.",
                "While ScreenThyme is syncing with iCloud, moves wait until it finishes."
            ),
        ]
    )

    static let appNames = ScreenHelp(
        "App names and icons",
        summary: "Every kid's apps and websites, to give one a shorter name or a picture of your own. Every phone "
            + "shows it, for every kid, the block page included.",
        [
            topic(
                "What you see",
                "**Your names and icons** comes first: the apps and websites you renamed or gave a picture, each with "
                    + "Apple's name under yours. The rest follow by name.",
                "One row for each app or website, however many kids have it. Hidden ones are listed too, marked "
                    + "**Hidden**.",
                "Search at the top finds an app by your name, Apple's, or its bundle ID or website."
            ),
            topic(
                "Changing one",
                "Tap an app or website for its **Name, icon and category**, the same as the pencil on its details screen.",
                "**Name** gives it a shorter name than Apple's (\"Gmail\" for \"Gmail - Email by Google\"): it "
                    + "starts as Apple's name, to edit. **Use Apple's name** (or clearing the field) takes it back.",
                "**Icon** shows a picture from Photos instead of Apple's icon, cropped to a square. **Use Apple's "
                    + "icon** takes it back.",
                "Changes ask for Face ID, unless it matched since you opened ScreenThyme, and show under Alerts › Edits › All."
            ),
            topic(
                "Good to know",
                "Apps and websites appear once a kid's phone has seen them. Categories are renamed in "
                    + "**Settings** › **Categories**.",
                "Pull down to fetch the latest."
            ),
        ]
    )

    static let places = ScreenHelp(
        "Places",
        summary: "A map of where your kids' phones stayed, and your family's places from Wife360, like Home or "
            + "School, to see how much each app is used there.",
        [
            topic(
                "The map",
                "Choose **Day**, **Week**, **Month**, **Year** or **All time** above the map for the visits it, the "
                    + "counts and **Not named yet** cover.",
                "Blue circles are your family's places. Orange circles are spots where a phone stayed that no place "
                    + "covers, with the number of visits.",
                "A circle's width shows how unsure iOS was of where the phone was."
            ),
            topic(
                "Places and spots",
                "Your family's places come from Wife360: add, rename, move or remove them in **Wife360** › "
                    + "**Places**. ScreenThyme picks up changes within a few minutes.",
                "Tap a place or a spot to see it on a map with its address and visits. A spot with a named point "
                    + "nearby shows \u{201C}near\u{201D} and that name under its address.",
                "The **Sort** menu beside **Not named yet** orders the spots by **Most visits** (the default) or "
                    + "**Most recent**, newest visit first.",
                "Use during a visit inside a place's fence counts there. Kids' phones also note arriving and "
                    + "leaving, but iOS misses fences under 100 m.",
                "iOS lets a phone watch 20 fences, so with more places a kid's phone watches the nearest ones and "
                    + "those its schedule uses."
            ),
            topic(
                "Good to know",
                "Use the **Kid** picker to see one kid's visits.",
                "Use during a visit no place covers shows as **Other locations**, and use outside any visit as "
                    + "**While moving**.",
                "Visits come from iOS a few minutes after the phone arrives or leaves, sometimes later.",
                "Your kid's phone needs to allow ScreenThyme location Always, with Precise Location, and its iCloud "
                    + "account needs to be in your family's Wife360."
            ),
        ]
    )

    static let locationDay = ScreenHelp(
        "Use at a location",
        summary: "How your kid's phone was used at one location on this day: each app's time there, and when the "
            + "phone was there.",
        [
            topic(
                "What you see",
                "**Use (Apple's count)** is the total time on apps there, as Apple's Screen Time counts it.",
                "**Apps and websites**: each one's time there, most first. Tap one for its details.",
                "**Times there**: when the phone arrived and left. Use that straddles arriving or leaving is shared "
                    + "out by the minutes on each side."
            ),
            topic(
                "Locations",
                "A location is one of your family's places, **Other locations** (visits no place covers), or "
                    + "**While moving** (outside any visit)."
            ),
        ]
    )

    static let rawLocation = ScreenHelp(
        "Raw location",
        summary: "Everything your kid's phone reported about where it was on one day, for checking how places "
            + "work. Use the arrows to change the day.",
        [
            topic(
                "What you see",
                "The map numbers each visit, its circle as wide as its accuracy. Blue circles are the family's "
                    + "places.",
                "**Stays**: where the phone was and when, as worked out from its visits and fences.",
                "**Events**: every report, newest first, at the time it happened. Visits show their coordinates, "
                    + "accuracy and the place they matched."
            ),
            topic(
                "Reading the events",
                "**+** is how long after it happened iOS told ScreenThyme. iOS reports each visit when the phone "
                    + "arrives and again when it leaves.",
                "**Entered** and **Left** are fence crossings. **region** is how the phone watches a fence; "
                    + "**monitor** marks iOS's other way, in older events only."
            ),
        ]
    )

    static let changeHistory = ScreenHelp(
        "Change history",
        summary: "Every change to what your kid's phone enforces, by day, with who made it. It opens on the latest "
            + "change.",
        [
            topic(
                "What you see",
                "Each saved change to Screen Time, like Downtime, limits, Always Allowed or Blocked, with what "
                    + "changed. Moves between categories show here too.",
                "Temporary changes are marked in orange with how long they last, then show again when they change "
                    + "back. Changes still to come are under days marked **Coming up**.",
                "Each answer to a request for more time, and time changed or ended early.",
                "Marked **self-approved** (orange): time your kid took when no parent answered, with their reason.",
                "Under the latest change and each answer: **On** the kid's **phone at** the time it arrived, or "
                    + "**Not on** the kid's **phone yet** (orange). If it still hasn't arrived after 15 minutes, both "
                    + "parents get a notification. A phone with an older ScreenThyme doesn't say, so nothing shows."
            ),
            topic(
                "Good to know",
                "Each parent is named as they set **Your name** in Settings › You.",
                "Pull down to refresh."
            ),
        ]
    )
}
