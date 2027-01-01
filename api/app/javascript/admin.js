// The esbuild entry point for the admin UI. It puts the Web Awesome stylesheet, our Sass, Turbo,
// the Web Awesome components that the layouts use, and the Stimulus application into
// app/assets/builds/admin.js and admin.css. Propshaft then adds a fingerprint to each name. The
// build configuration is in esbuild.config.mjs.

// ⚠️ Web Awesome puts each rule in `@layer wa-native, wa-base, …`, and an unlayered rule wins over
// a rule in a layer, at each specificity and in each order. Thus our styles, which have no
// layer, win.
// ⚠️ Import the full stylesheet. `layers.css` defines `.wa-mobile-only` and the rule that hides
// `[data-toggle-nav]` on the desktop, and `utilities/fouce.css` gives `.wa-cloak`. A selection of
// the theme only, as web/ does, would remove both with no message.
import "@web.awesome.me/webawesome-pro/dist/styles/webawesome.css";
import "./styles/admin.scss";
// The fonts of the public site. ⚠️ They come from this host, because the CSP of OwnerFacing permits
// no other font source.
import "@fontsource/lato/latin-400.css";
import "@fontsource/lato/latin-700.css";
import "@fontsource/ibm-plex-sans-condensed/latin-700.css";

// Turbo installs itself at the load, and no code here uses its exports.
import "@hotwired/turbo";
import { Application } from "@hotwired/stimulus";

// <wa-page> imports button, drawer, and icon, thus those three come with it.
import "@web.awesome.me/webawesome-pro/dist/components/page/page.js";
import "@web.awesome.me/webawesome-pro/dist/components/card/card.js";
import "@web.awesome.me/webawesome-pro/dist/components/callout/callout.js";
// The line on the Location page between the address search and the race shortcuts.
import "@web.awesome.me/webawesome-pro/dist/components/divider/divider.js";
import "@web.awesome.me/webawesome-pro/dist/components/badge/badge.js";
// The cards of the Spam page. wa-details and wa-dialog render their own chevron icon and close
// icon with <wa-icon library="system">, which gives inline data URIs from the component. Thus
// the "do not use <wa-icon>" rule does not apply to them.
import "@web.awesome.me/webawesome-pro/dist/components/details/details.js";
import "@web.awesome.me/webawesome-pro/dist/components/dialog/dialog.js";
import "@web.awesome.me/webawesome-pro/dist/components/relative-time/relative-time.js";
// The menu of a scheduled item on Home.
import "@web.awesome.me/webawesome-pro/dist/components/dropdown/dropdown.js";
import "@web.awesome.me/webawesome-pro/dist/components/dropdown-item/dropdown-item.js";
// The form controls. Each one is part of its form, thus it submits and appears in FormData as a
// native control does.
import "@web.awesome.me/webawesome-pro/dist/components/file-input/file-input.js";
import "@web.awesome.me/webawesome-pro/dist/components/input/input.js";
import "@web.awesome.me/webawesome-pro/dist/components/number-input/number-input.js";
import "@web.awesome.me/webawesome-pro/dist/components/radio-group/radio-group.js";
import "@web.awesome.me/webawesome-pro/dist/components/radio/radio.js";
import "@web.awesome.me/webawesome-pro/dist/components/slider/slider.js";
import "@web.awesome.me/webawesome-pro/dist/components/color-picker/color-picker.js";
import "@web.awesome.me/webawesome-pro/dist/components/select/select.js";
import "@web.awesome.me/webawesome-pro/dist/components/option/option.js";
import "@web.awesome.me/webawesome-pro/dist/components/switch/switch.js";
// The "Processing" state of a track on the Course maps page, and of a file on the media uploader.
import "@web.awesome.me/webawesome-pro/dist/components/spinner/spinner.js";
// The messages of the admin, in the corner. wa-toast imports wa-toast-item.
import "@web.awesome.me/webawesome-pro/dist/components/toast/toast.js";
// The ring beside the character count of the Posts page.
import "@web.awesome.me/webawesome-pro/dist/components/progress-ring/progress-ring.js";
// The Posts page.
import "@web.awesome.me/webawesome-pro/dist/components/textarea/textarea.js";
import "@web.awesome.me/webawesome-pro/dist/components/checkbox/checkbox.js";
import "@web.awesome.me/webawesome-pro/dist/components/checkbox-group/checkbox-group.js";
// The Threads topic field of the Posts page.
import "@web.awesome.me/webawesome-pro/dist/components/combobox/combobox.js";
// The Write and Preview tabs of the Posts page. ⚠️ All three are necessary: a tab group
// imports neither its tabs nor its panels, and without them the page renders the words of each
// panel one after the other, with no tab.
import "@web.awesome.me/webawesome-pro/dist/components/tab-group/tab-group.js";
import "@web.awesome.me/webawesome-pro/dist/components/tab/tab.js";
import "@web.awesome.me/webawesome-pro/dist/components/tab-panel/tab-panel.js";
// The schedule fields of the Posts page.
import "@web.awesome.me/webawesome-pro/dist/components/date-input/date-input.js";
import "@web.awesome.me/webawesome-pro/dist/components/time-input/time-input.js";

import DialogController from "./controllers/dialog_controller";
import LocationMapController from "./controllers/location_map_controller";
import JobStatusController from "./controllers/job_status_controller";
import CardMapController from "./controllers/card_map_controller";
import ChoiceLimitController from "./controllers/choice_limit_controller";
import MapPreviewController from "./controllers/map_preview_controller";
import ShareCardController from "./controllers/share_card_controller";
import MenuController from "./controllers/menu_controller";
import LinkedSidesController from "./controllers/linked_sides_controller";
import RepublishController from "./controllers/republish_controller";
import ToastController from "./controllers/toast_controller";
import SocialController from "./controllers/social_controller";
import SocialPostController from "./controllers/social_post_controller";
import SocialStoryController from "./controllers/social_story_controller";
import SocialTypeController from "./controllers/social_type_controller";
import StoryFrameController from "./controllers/story_frame_controller";
import MediaUploadController from "./controllers/media_upload_controller";
import FileSubmitController from "./controllers/file_submit_controller";

// window.Stimulus stays available for a debug session in the console, but the code registers each
// controller through the local variable, because a static analysis cannot see the global.
const application = Application.start();
window.Stimulus = application;
application.register("dialog", DialogController);
application.register("location-map", LocationMapController);
application.register("job-status", JobStatusController);
application.register("card-map", CardMapController);
application.register("choice-limit", ChoiceLimitController);
application.register("map-preview", MapPreviewController);
application.register("share-card", ShareCardController);
application.register("menu", MenuController);
application.register("linked-sides", LinkedSidesController);
application.register("republish", RepublishController);
application.register("toast", ToastController);
application.register("social", SocialController);
application.register("social-post", SocialPostController);
application.register("social-story", SocialStoryController);
application.register("social-type", SocialTypeController);
application.register("story-frame", StoryFrameController);
application.register("media-upload", MediaUploadController);
application.register("file-submit", FileSubmitController);
