// Added to the DocC pages by scripts/build-website.sh.

// The Containers app shows the documentation in its help window, and adds this to its web
// view's user agent. There, the website's footer is hidden, and the page follows the app's
// appearance instead of the one saved on the website.
const isInAppHelp = navigator.userAgent.includes("ContainersHelp");

if (isInAppHelp) {
    document.documentElement.dataset.inAppHelp = "";
    document.body.dataset.colorScheme = "auto";
} else {
    // DocC applies the saved appearance to the body from its own footer, which the custom
    // footer replaces, so this applies it instead. The custom footer's selector updates it
    // after that.
    try {
        const scheme = localStorage.getItem("developer.setting.preferredColorScheme");
        if (scheme) {
            document.body.dataset.colorScheme = scheme;
        }
    } catch {
        // Private browsing can refuse storage; DocC's default, Auto, applies.
    }
}
