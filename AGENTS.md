# AGENTS.md

Guidance for coding agents working in this repository.

## Build / Test / Format

The project is a single Xcode project with two schemes:

- `Containers (macOS)` builds the app and the `ContainersCore` framework it embeds, and runs all the project's tests. Add new test targets to this scheme's test action.
- `ContainersCoreTests` runs only the framework's tests. The app target has no tests yet.

Signing reads `DEVELOPMENT_TEAM` from `Configuration/Local.xcconfig`, which is ignored by git. Copy `Configuration/Local.xcconfig.example` and fill in a team ID.

```bash
xcodebuild -project Containers.xcodeproj -scheme 'Containers (macOS)' build
```

```bash
xcodebuild -project Containers.xcodeproj -scheme 'Containers (macOS)' -destination 'platform=macOS' test
```

```bash
xcrun swift-format lint -r --configuration .swift-format Containers ContainersCore ContainersCoreTests
```

- The app target runs the same lint as a build phase, so warnings show up in every build. Keep it clean.
- `.swift-format` and `.swift-format-nolint` hold the project's style. Don't change them. Format only the files you touched: `xcrun swift-format format -i --configuration .swift-format <files>`. Never run it with `respectsExistingLineBreaks: false`.
- `Builder.pb.swift` and `Builder.grpc.swift` are generated from BuildKit's protocol. Don't edit them.

## Architecture

The app runs Linux containers with Apple's [Containerization](https://github.com/apple/containerization) package, in process: the container system runs inside the sandboxed app, with no separate server, XPC service or helper processes.

Calls flow in one direction:

```
SwiftUI / AppKit views
  → ContainerSystem and managers  (ContainersCore, @MainActor, public)
    → ContainerSystem.…Service (internal)
      → Services     (ContainersCore, internal)
        → Containerization
```

- `ContainerSystem` (`ContainerSystem.shared`) is the container system itself: its status and lifecycle, the folders it can keep its data in (`+AppRoot`), and the services it runs, created on start and released on stop. It holds the state the managers share, such as setup progress and reports, and installs the prerequisites (kernel, init image) on first start.
- The framework's public objects are `ContainerSystem` and one manager per domain, along with the value types they take and return. The system is not a manager: it's the one running thing the managers work in. The services and everything else below them are internal.
- Managers are thin handles over the container system, one per domain. `ImageManager()` uses `ContainerSystem.shared`; tests pass a `MockContainerSystem` through `init(testSystem:)`. A manager can use any service, but never another manager.
- Services are what the container system runs: internal types that hold the state of containers, images, kernels and reports. There's one service per domain (`ContainerService`, `ImageService`, `NetworkService`, `VolumeService`, `KernelService`, `ReportService`, `DNSService`). A service is an actor only when it has mutable state to protect (`ContainerService`, `ReportService`, `DNSService`); one that only holds `let`s is a `Sendable` struct. Only the container system creates them, when the system starts, and lets go of them when it stops. Everything else reaches them through the container system's internal, throwing `…Service` properties: managers and `Build/`. Nothing works while the system is stopped, by design.
- Progress is Foundation's `Progress`. A method that reports progress takes `progress: Progress? = nil`, sets `totalUnitCount` to its own steps and runs each with `progress.performStep("…") { step in … }` (`Progress/Progress+Steps.swift`). Callers compose operations by weighting steps with `pendingUnitCount`.
- Failed work is recorded by `ReportManager` through `ReportService` into `ReportStore`: a plist manifest plus one gzipped body per report. Managers that delete resources also delete their reports through `ReportService`.
- Errors are thrown as they are. Views turn them into an `ErrorAlert`; the framework and app models never build alerts.
- Managers return resources: `ManagedContainer`, `ImageResource`, `VolumeResource` and `NetworkResource`, each conforming to `ManagedResource` with validated `ResourceLabels`. A resource is its `…Configuration`, the part that's stored, plus what it is doing now where the app knows it (`ManagedContainer.status`). A relation between resources isn't part of either: whether an image or volume is in use comes from its own call (`ImageManager.digestsInUse()`, `VolumeManager.namesInUse()`).
- Each resource type is designed for what the app needs. Where the container CLI's source file for a type then fits as written, it's used verbatim with its Apache 2.0 header (`ContainerStatus.swift`); such a file is never adapted, and the app's design never bends to fit one.

## ContainersCore layout

Layer first, with domains inside each layer:

- `System/`: the public `ContainerSystem` and its extensions (`+AppRoot`, `+Configuration`, `+Prerequisites`, `+Services`), with the internal `Services/` inside it, since the system owns the services. A service split across files gets a folder of its own (`Container/`, `DNS/`); the rest are single files (`ImageService`, `NetworkService`, `VolumeService`, `KernelService`, `ReportService`). "Runtime" is kept for the helper that runs one container (`runtimeHandler`).
- `Managers/`: `ContainerManager`, `ImageManager`, `VolumeManager`, `NetworkManager`, `ReportManager`.
- `Container/`, `Image/`, `Network/`, `Volume/`: value types for each domain: what's stored (`ContainerConfiguration`, `VolumeConfiguration`, `NetworkConfiguration`) and the resources the managers return (`ManagedContainer`, `ImageResource`, `VolumeResource`, `NetworkResource`). `ContainerSnapshot` is the container service's own record of a running container; `ContainerManager` turns it into a `ManagedContainer`, and nothing outside the framework sees it.
- `Common/`: types every domain shares, such as `ManagedResource` and `ResourceLabels`.
- `Build/`: the BuildKit client. `Builder/` holds the gRPC client and the builder container's controller; `BuildPipeline/` handles the stream, split by concern (`+ImageResolver`, `+ContentStore`, `+FSSync`, `+Export`, `+Stdio`).
- `Persistence/`, `Log/`, `Progress/`, `Reports/`: one folder per infrastructure concern.

## Containers (app) layout

Layer first:

- `ContainersApp.swift`: scenes, window IDs and the objects put in the environment.
- `Models/`: value types, grouped by feature to mirror `Views/` (`Containers/`, `Images/`, `Volumes/`, `Reports/`, `Dashboard/`, `System/`), with `App/` for what describes the app itself (`AppInfo`, `AppVersion`, `AppLink`) and `Shared/` for what several features use (`Icon`, `Tips`, `ResourceID`, `ResourceEntry`). Models never fetch or do work. How the app presents a model, including a `ContainersCore` type, is a `Type+Topic.swift` extension beside it in the same feature folder (`Report+Appearance`, `ContainerSystem.Status+Message`, `ImageResource+Display`). Detail windows, Info and Inspect panes and sheets use the resources themselves; there's no app-side copy of a resource.
- `ViewModels/`: `@Observable` objects that hold state and actions for views: `RegistryLookup`, owned by the pull sheet with `@State`, and `SystemActions`, created by the app and shared by the menu bar and the status bar.
- `Utilities/`: app-wide objects not tied to a screen (`ActivityCenter`), support types (`ProgressObserver`, `WindowResizer`), and every extension of Apple's framework types that isn't a view, even one a single feature uses (`UserDefaults+Settings`, `NSSavePanel+Sheet`, `NSToolbar+Shape`, `OpenWindowAction+Report`).
- `Controllers/`: AppKit controllers only, such as the `NSToolbarDelegate` objects. Their `NSViewRepresentable` binders live in `Views/`.
- `Views/<Feature>/`: views only, one folder per screen, plus extensions of view types that screen uses (`View+FixedSidebarWidth` in `Views/Settings/`). `Views/Shared/` holds complete units that appear once on a screen (`TableView`, `DetailView`, `CreateView`, `ScopeBar`). `Views/Components/` holds small reusable elements that can repeat on a screen (`BarToggle`, `SearchToken`, form rows), and the view extensions several screens share (`View+RowTint`, `View+DefaultAction`, `Image+Icon`).
- `Supporting Files/`: Info.plist, assets and entitlements. Don't rename it; the Info.plist membership exception depends on the path.

Rules for where logic goes:

- Split a large view into subviews or modifiers first. Add a view model only when that isn't enough.
- Exactly one place drives each fetch: a view, its view model, or an app-owned object. Fetching for display never happens in a model.
- A sheet with up to three fields keeps them as `@State` properties. From four fields on, they go into a `…Form` value model with an `isComplete` check (`ContainerCreateForm`, `ImageBuildForm`, `VolumeCreateForm`), held in a `form` property. A form keeps what the person entered as entered; the view turns it into the framework's types when the work starts.
- Long-running work (pull, build, create, start, stop, delete) runs through `ActivityCenter`, so its progress and failures show on the resource's row.
  - A task (`ContainerSystemTask`) is identified by what it works on, its `Subject`: a resource's `ResourceID`, or for a load, the archive it reads. Its `target` is the `ResourceID` of what it acts on or makes, which a load learns once it has read the archive. A `ResourceID` carries its kind (`.container`, `.image`, `.volume`), as names are unique only within a kind; an image's is its normalized reference. Reports are filed under the target's name.
  - Work starts with `start(on:)`, or `start(making:from:)` for a load, which claims the images it will make with `claim(_:forWorkOn:)` once it has read the archive and before it records any, failing if other work on them is under way. There's one task per subject at a time, as two pieces of work on the same resource would race: starting work replaces one that has ended there, and does nothing while one runs. A table row's ID is the same `Subject`, so a row and the task on it are known alike.
  - A table gets its entries from `activityCenter.entries(for:ofKind:…)`: a `ResourceEntry<Resource>` holds the resource (`nil` while work is still making it), a snapshot of its task or unread failure, and whether it's in use. Columns sort by key paths on the entry, in a `nonisolated extension ResourceEntry where Resource == …` beside the resource's display extension, and its name column draws a `ResourceNameCell`.
  - Anywhere else, ask the activity center about a resource by its `ResourceID` (`isWorking(on:)`) rather than storing the task on the resource.
  - Work isn't resumed, so work that's stopped removes everything it made: temporary folders, images a pull, load or build added (`ImageService.discard(references:)`), and the container, the image it pulled and the volumes made for a container being created. What existed before the work started is never removed. Anything the work makes belongs inside it, so a retry makes it again. What a quit or crash interrupts is removed when the system next starts, before any work can run: the work folders (`ContainerSystem.workFolders(in:)`), container bundles that can't be read, and content and snapshots no image uses.

## Naming

- Suffixes mean one thing each:
  - `Store`: persistence (`ReportStore`, `DefaultsStore`).
  - `Manager`: a framework facade over a collection of resources (containers, images, …). A type that is one running thing is named after it instead (`ContainerSystem`).
  - `Service`: an internal type the container system runs.
  - `Controller`: an AppKit controller.
  - `Center`: an app-wide hub (`ActivityCenter`).
- What the container system manages is a resource (`ManagedContainer`, `ImageResource`, `VolumeResource`, `NetworkResource`); the part of it that's stored is its `…Configuration`. A model a view draws one of per row or point is an `…Entry` (`ResourceEntry<Resource>`, for every resource table), never a `…Row`: `…Row` and `…Cell` are the views that draw it. `TableView` and `TableRowActions` call that value `RowValue`. Value copies of live state are `…Snapshot` (`ContainerSystemTask.Snapshot`); what a person enters in a sheet is a `…Form`, named subject first (`ContainerCreateForm`, `ImageBuildForm`); a description of work handed to whatever performs it is `…Request` (`RegistryRequest`); a lifecycle enum is a nested `Status` (`ContainerSystem.Status`).
- Where a type mirrors one in Containerization, keep its name and shape. Never give a model a bare `Container`, `Image` or `Network` name: Containerization already uses them for its own types.
- Extension files are `Type+Topic.swift`, never `Type+Extensions.swift`. One primary type per file.

## Conventions

- **Concurrency:** Swift 6 language mode. The app target defaults to `MainActor` isolation; the framework is nonisolated by default. Add `nonisolated` only where the compiler needs it (table sort key paths, `Layout`, AppKit overrides that AppKit calls off the main actor), and group such constants in a `nonisolated` enum rather than marking each one.
- **Layout:** 180 columns is a ceiling, not a target: most lines stay under about 110. A call or signature that gets long goes one argument per line, with `)` on its own line. Don't nest a call inside another call's arguments (`append(Item(…))`); name the value first. Long `if`/`guard` conditions break at their commas, with `else {` on its own line. Blank lines contain no spaces.
- **Comments:** few, around 6% of lines. Comment only where the code would otherwise be "fixed" into something broken: an AppKit or SwiftUI ordering constraint, an API contract, an isolation assumption. State the reason itself. Don't narrate what the code does, record history, or justify a design by pointing at another app ("as Xcode does").
- **`let` over `var`:** a stored property is `var` only when something writes it after creation, such as a binding, a modified copy or state filled in later.
- **Native over forced:** accept AppKit's and SwiftUI's own sizing, toolbar behavior and dividers instead of working around them. The dashboard and detail toolbars are AppKit's for that reason.
- **Foundation first:** prefer platform APIs (`Progress`, `URLCache`, `@AppStorage` for state a view keeps in user defaults) over hand-written equivalents.
- **Unreleased:** the app hasn't shipped. Renaming storage keys, folders or labels needs no migration code yet.

## Tests

- Swift Testing only. Tests cover `ContainersCore` and don't start virtual machines.
- One suite per file: `FooTests.swift` holds `@Suite("Foo") struct FooTests`, with traits after the name (`@Suite("Volume manager", .serialized)`).
- Tests read `@Test("Short sentence-case phrase") func camelCaseName()`, with no `test` prefix.
- Each test works in its own `TemporaryDirectory` (`ContainersCoreTests/Support`) and removes it with `defer`. Tests that need managers use `MockContainerSystem` (`ContainersCoreTests/Mocks`); service tests build the service directly over a temporary folder.

## Releases

- To test a build before choosing a version, run `containers-testflight.yml` from the Actions tab on any branch; it uploads the build to TestFlight with no tag or release.
- To release, set `MARKETING_VERSION` (such as `0.2`), then push a tag with that number on `main`. `containers-testflight.yml` checks that the tag is on `main`, that `containers-build.yml` passed on it and that it matches the version, uploads the final build to TestFlight, and creates a draft GitHub release for the tag.
- Release notes are written by hand in the draft release, under a `## What's Changed` heading: one `- ` bullet per change in the imperative, with its pull requests and no ending period, such as `- Fix memory leaks after closing windows, failed container starts and image builds (#5, #7)`. The repository keeps no changelog.
- The App Store What's New text and the website's release notes cover the same changes, without the pull requests and only those that matter to people using the app. The website follows Apple's update notes: What's New and Resolved Issues sections, features described by what they do, fixes in the present tense (`Fixes a typo in the New Container sheet`), no ending periods, and a summary sentence only for a release with a single fix.
- Once the version is live, run `containers-release.yml` from the Actions tab; it adds a Mac App Store link to the draft's notes and publishes it.

## Requirements

- macOS 26 or later on Apple silicon.
- Xcode 26 or later, Swift 6.
- [apple/containerization](https://github.com/apple/containerization) 0.28.0 or later, up to the next major version, through Swift Package Manager.
- The Linux kernel and init image are downloaded when the app first starts the container system.
