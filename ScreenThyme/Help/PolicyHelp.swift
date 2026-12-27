import BugFilerUI
import Foundation

/// Help for a kid's Screen Time policy on a parent's phone and its editors: Downtime, App Limits, lists, choosing
/// apps, Content & Privacy and saving; and a kid's schedule of modes.
extension ScreenHelp {
    // MARK: - The policy

    static let policy = ScreenHelp(
        "Screen Time",
        summary: "Your kid's Screen Time rules: when the phone rests, how long apps can be used each day and what "
            + "never opens. ScreenThyme enforces them on your kid's phone itself, in place of Apple's Screen Time.",
        [
            topic(
                "What you see",
                "**Downtime**, **App Limits**, **Limit warnings** and **Self-approval**, then **Lists** "
                    + "(**Always Allowed**, **Uncounted**, **Blocked**, **Websites inside apps** and the lists you "
                    + "add) and **Content & Privacy**.",
                "**Always Allowed**, **Uncounted** and **Blocked** say in orange how many entries aren't the same as "
                    + "your other kids' lists.",
                "A limit can show extra time a parent gave today, when your kid asked for more, and how much of it "
                    + "your kid approved for themselves when no parent answered.",
                "A limit with a goal shows the **Limit** you set, the **Goal**, and the limit **Now**, adapted by how "
                    + "the last days went."
            ),
            topic(
                "How the rules fit together",
                "**Downtime** blocks the whole phone, or only some apps, between set times. **App Limits** block "
                    + "their apps for the rest of the day once they've been used that long, and **Blocked** apps never "
                    + "open.",
                "**Always Allowed** apps work during Downtime and breaks and don't count toward limits. ScreenThyme "
                    + "and Phone always work.",
                "**Uncounted** apps, chosen from Always Allowed, are also left out of the day's total.",
                "**Websites inside apps** opened in an app's own browser follow that app's rules instead of their "
                    + "own.",
                "Lists you add with **Add list** do nothing by themselves: each names some apps, websites and "
                    + "categories, so you can choose them all at once in Downtime, a limit, Always Allowed, "
                    + "Uncounted or Blocked. A change to one changes everything that uses it.",
                "**Limit warnings** post a notification on your kid's phone once a share of a limit's time is used, "
                    + "such as 75%: add one, step it 5% a tap, swipe it left to delete it. Each comes once a day per "
                    + "limit.",
                "Breaks come from the **Utilization** of the family policy in effect (**Settings** › **Policies**), "
                    + "chosen for your kid's Default and scheduled policies under **Schedule**. Your phone doesn't "
                    + "show when a break is running.",
                "**Self-approval**: with **Can approve their own time** on, your kid can approve their own request "
                    + "for more time (Downtime, breaks and limits, never Blocked apps or Always Allow) when no parent "
                    + "answers, with a reason; you're alerted at once. Set a wait, in steps of 5 minutes, to answer "
                    + "first: your kid's phone counts it down from the request, and your request alert says when it "
                    + "ends. It starts on, with a 10-minute wait. Turn it off and requests only wait for a parent."
            ),
            topic(
                "Saving changes",
                "Your edits wait until you tap **Save**, which asks whether they're permanent or for some days. "
                    + "**Revert** throws them away.",
                "Changes you made for your other kids from Always Allowed, Uncounted or Blocked wait too, and are "
                    + "saved with the same choice, each in that kid's own change history.",
                "Saving asks for Face ID, so no one else can change the rules on your phone. Once it matches, more "
                    + "changes, approvals and unlocks don't ask again until you leave ScreenThyme or your phone locks.",
                "Saved changes go to iCloud, and your kid's phone picks them up at its next check-in, usually within "
                    + "a minute or two of use; sooner when your phones are near each other with ScreenThyme open.",
                "Temporary changes are listed under **Temporary changes** until they change back by themselves at "
                    + "midnight. **Change history** lists every change and who made it."
            ),
            topic(
                "Good to know",
                "Turning off the **Enforce** switch at the top lifts every rule on your kid's phone, Content & "
                    + "Privacy included.",
                "Don't set up Screen Time for your kid in the iPhone's Settings: it would take back the usage data "
                    + "ScreenThyme needs.",
                "Swipe a Downtime, limit, limit warning or a list you added left to delete it.",
                "Scheduled policies, like Swimming or Skiing, are on the kid's **Schedule** screen, under Settings."
            ),
        ]
    )

    static let savePolicy = ScreenHelp(
        "Save changes",
        summary: "Choose how long your changes last and check what changed, then tap **Save** to send them to your "
            + "kid's phone.",
        [
            topic(
                "Permanent or temporary",
                "**Permanent** changes stay until someone changes them again.",
                "**Temporary** changes last **Today only** or for up to 30 days from today, then change back by "
                    + "themselves at midnight, on your kid's phone too, even without internet."
            ),
            topic(
                "What changes back",
                "Only what this save changed goes back. Anything changed again before then stays as it was changed.",
                "Until then, the change is listed under **Temporary changes** on the Screen Time screen."
            ),
            topic(
                "Other kids",
                "**Also for** lists what you changed for your other kids from Always Allowed, Uncounted or Blocked. "
                    + "They're saved with the same choice, permanent or temporary, each in that kid's own change "
                    + "history."
            ),
            topic(
                "Face ID",
                "**Save** asks for Face ID, unless it matched since you opened ScreenThyme. Leaving ScreenThyme or "
                    + "locking your phone asks again next time.",
                "If your face doesn't match, or you cancel, nothing is saved and your edits stay, to save again."
            ),
            topic(
                "After you save",
                "Your kid's phone picks up the changes at its next check-in, usually within a minute or two of use.",
                "The save is noted in **Change history**, with who made it and, for a temporary one, when it changes "
                    + "back.",
                "**Cancel** goes back to your edits without saving them."
            ),
        ]
    )

    // MARK: - Editors

    static let downtimeEditor = ScreenHelp(
        "Downtime",
        summary: "A stretch of time when your kid's phone rests: the whole phone, or only some apps, is blocked from "
            + "one time until another.",
        [
            topic(
                "Setting it up",
                "Give it a **Name**, then choose when it starts (**From**) and ends (**Until**). It can run past "
                    + "midnight, like a bedtime.",
                "**Whole phone** blocks everything but Always Allowed apps, ScreenThyme and Phone. **Some apps** "
                    + "blocks only what's under **Included**, and everything else keeps working. Swipe one of those left "
                    + "and tap **Remove** to take it out.",
                "Under **Days**, turn on the days it's for. With none on, it's every day."
            ),
            topic(
                "How it works",
                "A Downtime that runs past midnight belongs to the day it starts: Friday's bedtime runs into "
                    + "Saturday morning as Friday's.",
                "During Downtime your kid can ask you for more time from the block page, or take one more minute "
                    + "once each Downtime."
            ),
            topic(
                "Good to know",
                "**Done** stays off until it has a name, its start and end differ and, for **Some apps**, something "
                    + "is included.",
                "**Done** adds it to your edits. Tap **Save** to send it to your kid's phone."
            ),
        ]
    )

    static let limitEditor = ScreenHelp(
        "App Limit",
        summary: "How long some apps, or the whole phone, can be used each day. Once the time is used up, they're "
            + "blocked until midnight.",
        [
            topic(
                "Setting it up",
                "**Name** is optional: left empty, the limit is named after what it limits. **On** turns it off and "
                    + "on without deleting it.",
                "Set the time a day with the stepper, 5 minutes a tap; hold **+** or **−** to go faster.",
                "Under **Other days**, give a weekday its own time. Swipe a day left and tap **Same** to go back to "
                    + "the time a day."
            ),
            topic(
                "Goal",
                "**Goal** makes the limit adapt. Set a goal below the limit, what comes off the limit after a day over "
                    + "the goal (**When missed**), and what goes back on after a day within it (**When met**).",
                "The limit never goes below the goal or above the time you set. A day at exactly the goal meets it, "
                    + "and extra time you give counts as use.",
                "With **Other days**, the same cut comes off every day's own time.",
                "Your kid's phone judges each day after midnight. A day it had no data for changes nothing.",
                "**Goal history** shows each day, its result and how the limit changed. Turning the goal off, saving, "
                    + "and turning it on again starts over from the full limit."
            ),
            topic(
                "What it limits",
                "**All apps and websites** counts everything but Always Allowed apps, ScreenThyme and Phone.",
                "Otherwise, tap **Included** to choose apps, websites, categories and lists. Their time adds up "
                    + "toward the one limit. Swipe one in the list below left and tap **Remove** to take it out.",
                "An iPhone blocks at most 50 apps one by one, for limits, Downtime and Blocked together; the note "
                    + "below warns you past that. Categories and **All apps and websites** have no such cap."
            ),
            topic(
                "How it works",
                "Use is counted as it happens, and the limit blocks within about a minute of being reached.",
                "When it's used up, your kid can ask you for more time from the block page, or take one more minute "
                    + "once a day.",
                "It warns as the Screen Time screen's **Limit warnings** say.",
                "**Done** adds it to your edits. Tap **Save** to send it to your kid's phone."
            ),
        ]
    )

    /// A limit's goal, from a kid's own limits or an app's details, titled with the limit's name.
    static let limitGoal = ScreenHelp(
        "Goal",
        summary: "How a limit with a goal has gone, day by day, and how the limit changed.",
        [
            topic(
                "What you see",
                "**Limit** is the time set for the day, **Goal** the time to stay within, and **Now** the limit today, "
                    + "before any extra time.",
                "The chart shows each of the last 30 days: the bar is the time used, the solid line the limit that "
                    + "day and the dashed line the goal. A day without a bar wasn't judged or had no use."
            ),
            topic(
                "How it changes",
                "A day over the goal lowers the limit from the next day, never below the goal. A day within it raises "
                    + "the limit, never above the time set.",
                "The kid's phone decides after midnight. A day it had no data for changes nothing."
            ),
        ]
    )

    static let inAppSites = ScreenHelp(
        "Websites inside apps",
        summary: "Websites an app opens in its own browser, which then follow the app's rules instead of their own. "
            + "Libby, for one, opens amazon.com to send a book to Kindle.",
        [
            topic(
                "What you see",
                "**Apps** lists each app with the websites chosen for it. Tap one to see its websites.",
                "A website stands for its subdomains too: **amazon.com** covers **www.amazon.com** and "
                    + "**read.amazon.com**."
            ),
            topic(
                "What you can do",
                "Add an app first, then choose its websites: **Add app** lists an app from the app scan. Then tap it, "
                    + "tap **Edit** and choose its websites.",
                "Swipe an app left to delete it.",
                "Changes are sent to your kid's phone when you tap **Save** on the Screen Time screen."
            ),
            topic(
                "Good to know",
                "iPhone blocks a website the same way in every app, so a website chosen here works wherever its app "
                    + "does: during Downtime and breaks, and past limits, when the app is Always Allowed. A browser "
                    + "that's allowed then too, Safari for one, opens it as well; a blocked browser doesn't.",
                "A rule that names one of these websites itself, **Blocked**, a limit or Downtime for some apps, "
                    + "still blocks it everywhere, inside the app too. Their time still counts as it did.",
                "Only websites your kid's phone has visited are listed. If one is missing, open it in the app once; "
                    + "it shows up after ScreenThyme on your kid's phone next lists its websites (at most hourly)."
            ),
        ]
    )

    static let groupEditor = ScreenHelp(
        "List",
        summary: "Your own list of apps, websites and categories, so you can choose them all at once in "
            + "Downtime, limits, Always Allowed, Uncounted and Blocked. By itself it does nothing.",
        [
            topic(
                "Setting it up",
                "Give the list a **Name**, then tap **Included** to choose what's in it. Swipe one below left and tap "
                    + "**Remove** to take it out.",
                "An app can be in several lists. A list you add can't hold other lists."
            ),
            topic(
                "How it works",
                "Everything that uses the list follows it: add an app here, and every Downtime, limit, Always "
                    + "Allowed, Uncounted and Blocked that names the list covers it too.",
                "The note at the bottom says what uses the list now.",
                "Deleting one, by swiping it left on the Screen Time screen, takes it out of everything that used it."
            ),
            topic(
                "Good to know",
                "**Done** adds it to your edits. Tap **Save** on the Screen Time screen to send it to your kid's phone."
            ),
        ]
    )

    /// Choosing apps, websites, categories and lists for a Downtime, limit or list, titled as the screen is.
    static func itemSelection(_ title: String) -> ScreenHelp {
        ScreenHelp(
            title,
            summary: "Tap the apps, websites, categories and lists to include. A checkmark shows each one that's "
                + "chosen.",
            [
                topic(
                    "What you see",
                    "Only what's on your kid's phone is listed: the apps, websites and categories ScreenThyme found "
                        + "there.",
                    "**Categories** are Apple's, or the family's own sorting of them from **Settings** › "
                        + "**Categories**. **Lists** are the ones you added under Lists on the Screen Time screen.",
                    "**Not matched yet** holds apps ScreenThyme can't search or sort by name yet. They get a name the "
                        + "first time they're used for a minute."
                ),
                topic(
                    "What you can do",
                    "Search by name at the top.",
                    "Tap a row to choose it, and again to take it out. Your choices go back to the screen before; "
                        + "they're sent to your kid's phone when you tap **Save** on the Screen Time screen."
                ),
                topic(
                    "Good to know",
                    "A category covers all its apps, including ones installed later.",
                    "For **Uncounted**, only Always Allowed apps can be chosen.",
                    "For **Always Allowed**, **Uncounted** and **Blocked**, turn on **Also for** at the top to make "
                        + "each tick and untick for your other kids too, where their phone has it (for Uncounted, "
                        + "where it's Always Allowed for them).",
                    "With nothing listed, open ScreenThyme on your kid's phone and scan apps under Apps for Screen "
                        + "Time."
                ),
            ]
        )
    }

    // MARK: - Content & Privacy

    static let contentPrivacy = ScreenHelp(
        "Content & Privacy",
        summary: "Limits on what your kid's phone can install, buy, watch, browse and change.",
        [
            topic(
                "What's here",
                "**App Store**: block installing or deleting apps and in-app purchases, always ask for the password, "
                    + "and set the highest age rating for apps.",
                "**Media**: block explicit music, podcasts and books, set the highest movie and TV ratings, and "
                    + "block Apple Music.",
                "**Web**: under **Websites**, choose **Unrestricted**, **Limit adult websites** or **Allowed websites "
                    + "only**, then the lists of sites to allow or block.",
                "**Other** and **Changes**: block Siri and Game Center features, and stop changes to accounts, the "
                    + "passcode, cellular settings and the date and time."
            ),
            topic(
                "How it works",
                "Changes wait until you tap **Save** on the Screen Time screen, then reach your kid's phone at its "
                    + "next check-in, usually within a minute or two of use.",
                "They apply only while the **Enforce** switch on the Screen Time screen is on.",
                "**Require automatic date and time** keeps Downtime and limits from being dodged by changing the "
                    + "clock."
            ),
        ]
    )

    /// A web filter's list of sites, titled as the screen is: Always allow, Never allow or Allowed websites.
    static func websiteList(_ title: String) -> ScreenHelp {
        ScreenHelp(
            title,
            summary: "Websites for your kid's web filter, set under **Websites** in Content & Privacy.",
            [
                topic(
                    "The lists",
                    "With **Limit adult websites**, adult sites are filtered out. Sites in **Always allow** open "
                        + "anyway, and sites in **Never allow** never open.",
                    "With **Allowed websites only**, the sites in **Allowed websites** are the only ones that open."
                ),
                topic(
                    "What you can do",
                    "Type a site's address, like example.com, and tap **Add**.",
                    "Swipe a site left to delete it.",
                    "Changes are sent to your kid's phone when you tap **Save** on the Screen Time screen."
                ),
            ]
        )
    }

    // MARK: - Schedule

    static let schedule = ScreenHelp(
        "Schedule",
        summary: "Your kid's scheduled policies, like Swimming or Skiing: when each is scheduled, where it applies and "
            + "which of the family's policies it uses, and the policy for the rest of the time (**Default**). Your kid's "
            + "phone enforces the policy of the one in effect: its utilization, with breaks, and its prohibited "
            + "categories.",
        [
            topic(
                "What you see",
                "**Now** is the scheduled policy your kid is in, and until when. Outside them all it's **Default**. "
                    + "One scheduled now whose place your kid isn't at says so. Tap the policy under it to open it.",
                "**Default** is the policy your kid follows outside every scheduled policy: **None**, or one of the "
                    + "family's from **Settings** › **Policies**.",
                "**Scheduled policies** lists each with its times, where it applies and its policy. Tap one to "
                    + "change it.",
                "The Kids screen shows each kid's scheduled policy now, and a kid's page shows the day's schedule."
            ),
            topic(
                "How it works",
                "A scheduled policy is in effect at its times, on its days. A time past midnight belongs to the day it starts.",
                "One with a place applies only while your kid's phone is there: inside the place's own fence, or "
                    + "within the miles you chose of it. Where the phone is comes from the places watched on it "
                    + "(your family's places, from Wife360), so it can be a few minutes behind; while it's on the move or unknown, it "
                    + "isn't in effect.",
                "When two scheduled policies' times overlap, the higher one in the list wins. **Reorder** (shown when nothing is waiting to be saved) lets you drag them into "
                    + "order.",
                "Each one's policy, one of the family's from **Settings** › **Policies**, says which categories are "
                    + "allowed in it; outside them all, **Default**'s does. A scheduled policy without a family policy "
                    + "has none, even when **Default** has one. Kids' phones don't use policies yet."
            ),
            topic(
                "Saving changes",
                "**Add scheduled policy** and your changes to scheduled policies and **Default** wait until you tap "
                    + "**Save**, which asks for Face ID and "
                    + "whether they're permanent or for some days. **Revert** throws them away.",
                "Swipe one left to delete it. Each change is noted in **Change history**."
            ),
        ]
    )

    /// One mode (a scheduled policy, on screen): its name, times and place.
    static func modeEditor(isNew: Bool) -> ScreenHelp {
        ScreenHelp(
            isNew ? "New scheduled policy" : "Scheduled policy",
            summary: "A scheduled policy's name, when it's scheduled, where it applies and its policy.",
            [
                topic(
                    "What you can do",
                    "Give it a **Name**, like Swimming.",
                    "**Add a time** for each stretch it's scheduled: the days, when it starts (**From**) and ends "
                        + "(**Until**). Skiing might be Friday 12–3pm and Saturday and Sunday 9am–3pm: two times. "
                        + "Tap a time to change it; swipe it left to delete it.",
                    "Under **Where**, choose **Anywhere**, **At a place** (inside the place's fence) or **Near a "
                        + "place** (within the miles you choose of it). Places are added in **Wife360** › **Places**.",
                    "Under **Policy**, choose one of the family's policies, or **None**. Policies are made in "
                        + "**Settings** › **Policies**; one deleted there shows as deleted here until you choose "
                        + "another."
                ),
                topic(
                    "Good to know",
                    "**Done** adds this to your edits. Tap **Save** on the Schedule screen to keep it.",
                    "With no times, it's never in effect.",
                    "Kids' phones don't use its policy yet: nothing is blocked because of one."
                ),
            ]
        )
    }

    static let modeTime = ScreenHelp(
        "Time",
        summary: "When a scheduled policy is scheduled: its days, and when it starts and ends.",
        [
            topic(
                "What you can do",
                "Choose **From** and **Until**. A time can run past midnight; it belongs to the day it starts.",
                "Under **Days**, turn on the days it's for. With none on, it's every day.",
                "**Done** goes back to the scheduled policy."
            ),
        ]
    )
}
