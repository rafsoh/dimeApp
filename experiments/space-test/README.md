# Space Test

A throwaway app that answers one question before any shared spaces work starts in Dime: **when two people share a space
through iCloud, do changes from both of them arrive?** One developer reports that
[people who join a share can't send changes](https://developer.apple.com/forums/thread/843944).

It shares no code, data or iCloud container with Dime. Not for merging.

## Set up

You need two iPhones on iOS 17 or later, each signed in to a **different** iCloud account.

1. Open `experiments/space-test/SpaceTest.xcodeproj` in Xcode.
2. Under **Signing & Capabilities > iCloud**, tick `iCloud.com.rafaelsoh.dime.spaces`. If it isn't listed, add it with **+**.
   **A container can't be deleted once it exists.** Dime can use this same one later if the test passes.
3. Run the app on each phone from Xcode. Don't use TestFlight: it talks to Apple's live environment.

## Test

Keep the app open on both phones. iCloud decides when changes travel, so allow a few minutes before calling a step failed.

| | Do this | It passes when |
|---|---|---|
| 1 | Phone A: **Create Space**, **Send 1 Entry**, then **Invite** the other person. Phone B: open the invite | B shows Guest, and Received is 1 |
| 2 | A: **Send 10 Entries** | On A, Confirmed equals Sent |
| 3 | **B: Send 10 Entries** | **On B, Confirmed equals Sent. This is the one in doubt** |
| 4 | On each phone, swipe right on one of the other's entries to add $1, and swipe left on another to delete it | The count and total match on both |
| 5 | B: airplane mode, **Send 10 Entries**, close the app, turn airplane mode off, open it | On B, Confirmed equals Sent |
| 6 | B: **People**, then leave the space | The space goes from B and stays on A |
| 7 | A: invite B again. Once B has joined, A: **People**, then stop sharing | The space goes from B and stays on A |

After step 5, and again at the end, open **Log > Send Report** on both phones.

An entry is confirmed when the other phone has received it, marked it, and that mark has come back. So each one tests a new
record in one direction and an edit in the other.
