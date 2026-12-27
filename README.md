# Live Listen

The iPhone is the remote microphone; Bluetooth earbuds play the sound live. Requires iOS 17 or later.

## Build with a Mac
Open `LiveListen.xcodeproj` in Xcode 16 or later, choose your team under Signing & Capabilities,
change the bundle identifier to something unique, and run on an iPhone.

## Build without a Mac
1. Push this folder to a GitHub repository. The "Build iOS app" action runs automatically.
2. Download either `LiveListen-unsigned` artifact and unzip it to get the `.ipa`.
3. Sign and install it from Windows with a sideloading tool such as Sideloadly.
   With a free Apple ID the app must be reinstalled every 7 days.

## Use
1. Connect the earbuds in Settings > Bluetooth.
2. Turn the volume low, tap **Start listening** and allow the microphone.
3. Put the iPhone close to the person you want to hear. Choose the microphone facing them.

Sound is processed on the phone and is never recorded or sent anywhere. Tell people you are listening.

## Limit
"Isolate voices" separates speech from noise. It cannot pick one speaker out of several;
distance and microphone direction do that.
