// If you want to use Phoenix channels, run `mix help phx.gen.channel`
// to get started and then uncomment the line below.
// import "./user_socket.js"

// You can include dependencies in two ways.
//
// The simplest option is to put them in assets/vendor and
// import them using relative paths:
//
//     import "../vendor/some-package.js"
//
// Alternatively, you can `npm install some-package --prefix assets` and import
// them using a path starting with the package name:
//
//     import "some-package"
//

// Include phoenix_html to handle method=PUT/DELETE in forms and buttons.
import "phoenix_html"
// Establish Phoenix Socket and LiveView configuration.
import {Socket} from "phoenix"
import {LiveSocket} from "phoenix_live_view"
import topbar from "../vendor/topbar"
import {SessionHooks} from "./session_hooks"

let csrfToken = document.querySelector("meta[name='csrf-token']").getAttribute("content")
let liveSocket = new LiveSocket("/live", Socket, {
  longPollFallbackMs: 2500,
  params: {_csrf_token: csrfToken},
  hooks: SessionHooks
})

// Show progress bar on live navigation and form submits
topbar.config({barColors: {0: "#29d"}, shadowColor: "rgba(0, 0, 0, .3)"})
window.addEventListener("phx:page-loading-start", _info => topbar.show(300))
window.addEventListener("phx:page-loading-stop", _info => topbar.hide())

// connect if there are any LiveViews on the page
liveSocket.connect()

// expose liveSocket on window for web console debug logs and latency simulation:
// >> liveSocket.enableDebug()
// >> liveSocket.enableLatencySim(1000)  // enabled for duration of browser session
// >> liveSocket.disableLatencySim()
window.liveSocket = liveSocket

// Auto-dismiss flash messages after 5 seconds (matching React app behavior)
window.addEventListener("toast-mounted", (e) => {
  const toastId = e.detail.id;
  setTimeout(() => {
    const toastElement = document.getElementById(toastId);
    if (toastElement) {
      toastElement.style.transition = "opacity 0.3s ease-out";
      toastElement.style.opacity = "0";
      setTimeout(() => {
        toastElement.style.display = "none";
      }, 300);
    }
  }, 5000);
});

// Handle copy to clipboard events
window.addEventListener("phx:copy_to_clipboard", (e) => {
  if (navigator.clipboard && navigator.clipboard.writeText) {
    navigator.clipboard.writeText(e.detail.text).catch(console.error);
  } else {
    // Fallback for older browsers
    const textArea = document.createElement("textarea");
    textArea.value = e.detail.text;
    document.body.appendChild(textArea);
    textArea.focus();
    textArea.select();
    try {
      document.execCommand('copy');
    } catch (err) {
      console.error('Failed to copy text: ', err);
    }
    document.body.removeChild(textArea);
  }
});

// PWA Installation functionality
let deferredPrompt;
let pwaInstallButton = null;

// Listen for the beforeinstallprompt event
window.addEventListener('beforeinstallprompt', (e) => {
  // Prevent the mini-infobar from appearing on mobile
  e.preventDefault();
  // Stash the event so it can be triggered later
  deferredPrompt = e;
  // Show the PWA install button if it exists
  if (pwaInstallButton) {
    pwaInstallButton.style.display = 'block';
  }
});

// Handle PWA install button click
window.addEventListener("phx:install_pwa", () => {
  if (deferredPrompt) {
    // Show the install prompt
    deferredPrompt.prompt();
    // Wait for the user to respond to the prompt
    deferredPrompt.userChoice.then((choiceResult) => {
      if (choiceResult.outcome === 'accepted') {
        console.log('User accepted the PWA install prompt');
      } else {
        console.log('User dismissed the PWA install prompt');
      }
      deferredPrompt = null;
      // Hide the install button
      if (pwaInstallButton) {
        pwaInstallButton.style.display = 'none';
      }
    });
  }
});

// Listen for successful PWA installation
window.addEventListener('appinstalled', () => {
  console.log('PWA was installed');
  // Hide the install button
  if (pwaInstallButton) {
    pwaInstallButton.style.display = 'none';
  }
});

// Register PWA install button when it's mounted
window.addEventListener("phx:pwa_button_mounted", (e) => {
  pwaInstallButton = document.getElementById(e.detail.id);
  // Check if PWA is already installed or not installable
  if (window.matchMedia && window.matchMedia('(display-mode: standalone)').matches) {
    // PWA is already installed
    if (pwaInstallButton) {
      pwaInstallButton.style.display = 'none';
    }
  } else if (!deferredPrompt) {
    // PWA is not installable or already dismissed
    if (pwaInstallButton) {
      pwaInstallButton.style.display = 'none';
    }
  }
});

// iOS PWA fullscreen optimization
function isiOS() {
  return /iPad|iPhone|iPod/.test(navigator.userAgent) && !window.MSStream;
}

function isStandalone() {
  return window.matchMedia('(display-mode: standalone)').matches ||
         window.navigator.standalone === true ||
         document.referrer.includes('android-app://');
}

// iOS-specific optimizations for hiding browser bars
if (isiOS()) {
  // Set viewport height to prevent browser bars
  function setViewportHeight() {
    let vh = window.innerHeight * 0.01;
    document.documentElement.style.setProperty('--vh', `${vh}px`);
  }

  // Prevent scrolling on iOS to avoid browser bars
  function preventIOSBounce() {
    document.body.style.position = 'fixed';
    document.body.style.width = '100%';
    document.body.style.height = '100%';
    document.body.style.overscrollBehavior = 'none';
  }

  // Force landscape orientation to stay in fullscreen
  function maintainFullscreen() {
    if (isStandalone()) {
      preventIOSBounce();
      setViewportHeight();

      // Prevent zooming
      document.addEventListener('gesturestart', function (e) {
        e.preventDefault();
      });

      document.addEventListener('gesturechange', function (e) {
        e.preventDefault();
      });

      document.addEventListener('gestureend', function (e) {
        e.preventDefault();
      });
    }
  }

  // Initialize iOS optimizations
  window.addEventListener('load', maintainFullscreen);
  window.addEventListener('resize', setViewportHeight);
  window.addEventListener('orientationchange', () => {
    setTimeout(setViewportHeight, 100);
    setTimeout(maintainFullscreen, 100);
  });

  // Prevent pull-to-refresh
  let startY = 0;
  document.addEventListener('touchstart', function(e) {
    startY = e.touches[0].pageY;
  });

  document.addEventListener('touchmove', function(e) {
    let y = e.touches[0].pageY;
    if (startY <= 10 && y > startY) {
      e.preventDefault();
    }
  }, { passive: false });

  // Prevent iOS Safari browser bars on input focus
  if (isStandalone()) {
    // Force scroll to top when input is focused to prevent browser bars
    document.addEventListener('focusin', function(e) {
      if (e.target.tagName === 'INPUT' || e.target.tagName === 'TEXTAREA') {
        setTimeout(() => {
          window.scrollTo(0, 0);
          document.body.scrollTop = 0;
        }, 100);
      }
    });

    // Prevent viewport changes on blur
    document.addEventListener('focusout', function(e) {
      if (e.target.tagName === 'INPUT' || e.target.tagName === 'TEXTAREA') {
        setTimeout(() => {
          window.scrollTo(0, 0);
          setViewportHeight();
        }, 100);
      }
    });
  }
}

