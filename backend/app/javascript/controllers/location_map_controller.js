import { Controller } from "@hotwired/stimulus";
import { i18nTable, t } from "../lib/i18n";
import { csrfHeader } from "../lib/csrf";
import { toast } from "../lib/toast";

// The only place with the version. The code loads Mapbox GL JS from the CDN of Mapbox and not
// from the bundle: it is several times the size of the admin bundle, and only this page needs
// it. The map already needs api.mapbox.com, thus the CDN adds no dependency.
const VERSION = "v3.9.0";
const SCRIPT_URL = `https://api.mapbox.com/mapbox-gl-js/${VERSION}/mapbox-gl.js`;
const STYLESHEET_URL = `https://api.mapbox.com/mapbox-gl-js/${VERSION}/mapbox-gl.css`;

// Six decimals is approximately 11cm, which is more accurate than a pin or the GPS of a phone.
// It also keeps the stored value easy to read.
const PRECISION = 6;

// The accuracy of a location with no name, approximately 110m. It agrees with
// LocationPresenter::DISPLAY_PRECISION. It applies to the screen only: the app stores PRECISION.
const DISPLAY_PRECISION = 3;

// The default size of the Mapbox pin.
const MARKER_SCALE = 1;

// ⚠️ Mapbox does not change its default marker offset ([0, -14]) with `scale`. Thus at each
// scale but 1, the point of the pin moves away from the coordinate. This offset follows the
// scale.
const MARKER_OFFSET = [ 0, -14 * MARKER_SCALE ];

// The zoom of the map after a stage that does not start on the map: an address, a race shortcut, or the
// location of the browser. It is near enough to show which building you are in.
const LOCATED_ZOOM = 14;

// The panel covers the left side of the map in a window that is at least this wide.
// ⚠️ The same width is in _location.scss and in the `mobile-breakpoint` of layouts/admin.html.erb.
const WIDE = "(width >= 768px)";

// At the module level, thus the code gets the script one time for each full page load.
// ⚠️ Do not use `content_for :head`: Turbo adds the elements of a new head at the end, thus this
// controller could connect before `mapboxgl` exists.
let loading = null;

/** @returns {Promise<object>} Mapbox GL JS. The code loads it at the first use. */
function loadMapbox() {
  if (window.mapboxgl) return Promise.resolve(window.mapboxgl);

  loading ||= new Promise((resolve, reject) => {
    const stylesheet = document.createElement("link");
    stylesheet.rel = "stylesheet";
    stylesheet.href = STYLESHEET_URL;
    document.head.appendChild(stylesheet);

    const script = document.createElement("script");
    script.src = SCRIPT_URL;
    script.addEventListener("load", () => resolve(window.mapboxgl));
    script.addEventListener("error", () => {
      // The next attempt adds both elements again, thus this one takes its own away.
      loading = null;
      stylesheet.remove();
      script.remove();
      reject(new Error("Mapbox GL JS failed to load"));
    });
    document.head.appendChild(script);
  });

  return loading;
}

/**
 * The location picker of the admin: a Mapbox map, and its pin is the location to save.
 *
 * A click on the map, a move of the pin, the button for the current location, the address box, and the
 * race shortcuts all stage a pair of coordinates. Nothing goes to Redis until you press Save location.
 * Save and Undo show only when the staged pair is different from the stored pair.
 *
 * ⚠️ Only the map needs `token`. The address box, the race shortcuts, and Save all go through the
 * server and are useful with no map. Thus no code here can stop early when there is no token.
 */
export default class extends Controller {
  static targets = ["map", "place", "status", "address", "actions", "save", "race"];
  static values = {
    token: String,
    style: String,
    latitude: String,
    longitude: String,
    overridden: Boolean,
    center: Array,
    zoom: Number,
    saveUrl: String,
    lookupUrl: String
  };

  connect() {
    // ⚠️ Turbo makes its snapshot of the page *before* the disconnect. Without this code, the
    // snapshot would contain the canvas of the map, and a restoration visit would make a second
    // map on top of the first one.
    this.teardown = this.teardown.bind(this);
    document.addEventListener("turbo:before-cache", this.teardown);

    // The words come from the locale file, through `data-admin-i18n`.
    this.i18n = i18nTable(this.element);

    // The value in Redis, and the value that the page would write. They are the same at the first
    // render, which is why the server renders the Save and Undo buttons hidden.
    this.stored = this.pair(this.latitudeValue, this.longitudeValue);
    this.staged = this.stored;
    this.saved = false;

    // The text that the server rendered. Thus Undo can put the page back when there is no stored
    // location, and this file does not repeat the text of the presenter.
    this.initial = {
      place: this.hasPlaceTarget ? this.placeTarget.textContent.trim() : "",
      status: this.hasStatusTarget ? this.statusTarget.textContent.trim() : ""
    };

    // The name of the stored location, thus Undo needs no second lookup.
    this.storedPlace = this.initial.place;
    this.markRace();

    if (this.tokenValue) this.start();
  }

  disconnect() {
    document.removeEventListener("turbo:before-cache", this.teardown);
    this.wide?.removeEventListener("change", this.pad);
    this.teardown();
  }

  teardown() {
    this.map?.remove();
    this.map = null;
    this.marker = null;
  }

  async start() {
    let mapboxgl;

    try {
      mapboxgl = await loadMapbox();
    } catch {
      toast(this.words("map_failed"), "danger");
      return;
    }

    // The visit can change while the browser gets the script.
    if (!this.element.isConnected || this.map) return;

    mapboxgl.accessToken = this.tokenValue;
    this.map = new mapboxgl.Map({
      container: this.mapTarget,
      style: this.styleValue,
      center: this.centerValue,
      zoom: this.zoomValue
    });
    this.map.addControl(new mapboxgl.NavigationControl(), "top-right");

    this.wide = window.matchMedia(WIDE);
    this.pad = () => this.map?.setPadding({ top: 0, right: 0, bottom: 0, left: this.wide.matches ? this.panelWidth : 0 });
    this.wide.addEventListener("change", this.pad);
    this.pad();

    this.map.on("click", (event) => this.stage(event.lngLat.lat, event.lngLat.lng));

    this.marker = new mapboxgl.Marker({
      draggable: true,
      scale: MARKER_SCALE,
      offset: MARKER_OFFSET
    });
    this.marker.on("dragend", () => {
      const { lat, lng } = this.marker.getLngLat();
      this.stage(lat, lng);
    });

    this.pin(this.staged);
  }

  /** @returns {number} The width of the map that the panel covers, thus the pin is in the part that shows. */
  get panelWidth() {
    const panel = this.element.querySelector(".location__panel");
    return panel ? panel.getBoundingClientRect().right - this.element.getBoundingClientRect().left : 0;
  }

  /** Stages the location that the browser gives. */
  locate() {
    if (!navigator.geolocation) return toast(this.words("geolocation.unknown"), "danger");

    this.report(this.words("locating"));
    navigator.geolocation.getCurrentPosition(
      ({ coords }) => this.element.isConnected && this.stage(coords.latitude, coords.longitude, { fly: true }),
      (error) => this.fail(this.words(`geolocation.${error.code}`) || this.words("geolocation.unknown")),
      { enableHighAccuracy: true, timeout: 10000 }
    );
  }

  /** Geocodes the text in the address box and stages the result. The lookup writes nothing. */
  async search(event) {
    // ⚠️ The form has no action. Without this code, Enter loads the page again.
    event.preventDefault();

    const address = this.hasAddressTarget ? this.addressTarget.value.trim() : "";
    if (!address) return toast(this.words("need_address"), "warning");

    this.report(this.words("searching"));
    // ⚠️ Two searches in a row must not let the slower answer win. It is the rule of preview().
    this.searchSeq = (this.searchSeq ?? 0) + 1;
    const seq = this.searchSeq;
    const result = await this.read({ address }, this.words("address_not_found"));
    if (!result || seq !== this.searchSeq) return;

    this.stage(result.latitude, result.longitude, { fly: true, place: result.place });
  }

  /** A race shortcut. The coordinates come from Contentful and are on the button. */
  useRace(event) {
    const { latitude, longitude } = event.currentTarget.dataset;
    this.stage(Number(latitude), Number(longitude), { fly: true });
  }

  /**
   * Stages a location: the pin moves there, the heading shows the name of that location, and the Save
   * button shows. This writes nothing.
   * @param {boolean} [options.fly] True to move the map also, for a stage that did not start on it.
   * @param {string} [options.place] A name that the caller already found. It saves a second
   *   lookup.
   */
  stage(latitude, longitude, { fly = false, place } = {}) {
    const staged = this.pair(latitude, longitude);
    if (!staged) return;

    this.staged = staged;
    this.saved = false;
    // A search that is still out must not move a pin that the owner put down after it.
    this.searchSeq = (this.searchSeq ?? 0) + 1;
    this.pin(staged);
    if (fly) this.map?.flyTo({ center: [ staged[1], staged[0] ], zoom: LOCATED_ZOOM });

    this.settle();
    if (place === undefined) this.preview(staged); else this.describe(place || this.format(staged));
  }

  /**
   * Writes the staged location. The action checks it and stores it in the same way as
   * POST /api/location, and it answers with the place name that the weather widget would use.
   */
  async save() {
    if (!this.staged || !this.changed) return;

    const staged = this.staged;
    this.report(this.words("saving"));
    this.saveTarget.loading = true;

    const result = await this.write(staged, this.words("refused"));
    this.saveTarget.loading = false;
    if (!result) return;

    // ⚠️ Use `staged`, and not `this.staged`. The pin can move again during the request, and a
    // mark of that pair as stored would turn Save off for a change that is not saved.
    this.stored = staged;
    this.saved = true;
    this.storedPlace = result.place || this.format(staged);
    // The heading names the staged location, and that can be another one now.
    if (this.key(this.staged) === this.key(staged)) this.describe(this.storedPlace);
    this.settle();
  }

  /**
   * Removes the staged location. The pin, the map, and the heading go back to the stored location,
   * or, when there is no stored location, to the empty page that the server rendered.
   */
  undo() {
    if (!this.changed) return;

    if (this.stored) {
      return this.stage(this.stored[0], this.stored[1], { fly: true, place: this.storedPlace });
    }

    this.staged = null;
    this.marker?.remove();
    this.describe(this.initial.place);
    this.settle();
  }

  /**
   * Puts the name of the staged location in the heading. It is the same name that the weather
   * widget would show, thus the page previews it before the save. A lookup that fails keeps the
   * last name, and does not make the heading empty.
   */
  async preview(staged) {
    const result = await this.read({ latitude: staged[0], longitude: staged[1] });
    // The pin can move during this request. A late answer must not name a place that is no longer
    // staged.
    if (!result || this.key(this.staged) !== this.key(staged)) return;

    this.describe(result.place || this.format(staged));
  }

  /** Makes the line below the heading, the two buttons, and the races agree with the staged location. */
  settle() {
    const pending = this.changed;
    // ⚠️ A button that hides loses the focus. The panel then has none, and a Tab starts at the top.
    const focused = this.actionsTarget.contains(document.activeElement);
    this.actionsTarget.hidden = !pending;
    if (!pending && focused) this.addressTarget.focus();

    this.markRace();
    this.report(this.sentence(pending));
  }

  /**
   * @param {boolean} pending True when the staged location is not saved.
   * @returns {string} The line below the heading.
   */
  sentence(pending) {
    if (pending) return this.stored ? this.words("status.unsaved", { place: this.storedPlace }) : this.words("status.unsaved_first");
    if (this.saved) return this.words(this.overriddenValue ? "status.just_saved_overridden" : "status.just_saved");

    return this.initial.status;
  }

  /** Marks the race whose place is the staged location. */
  markRace() {
    this.raceTargets.forEach((race) => {
      const { latitude, longitude } = race.dataset;
      const on = this.staged !== null && this.key(this.pair(latitude, longitude)) === this.key(this.staged);
      race.toggleAttribute("data-on", on);
      race.querySelector("[data-selected]").hidden = !on;
    });
  }

  /**
   * @param {string} key
   * @param {object} [values] The values that the sentence needs.
   * @returns {string} The words of one key below the i18n table of this controller.
   */
  words(key, values) {
    return t(this.i18n, key, values);
  }

  /** @returns {boolean} True if the staged location is different from the stored one. */
  get changed() {
    return this.key(this.staged) !== this.key(this.stored);
  }

  /** Compares two pairs by value. They are rounded, thus the comparison is exact. */
  key(pair) {
    return pair ? pair.join(",") : "";
  }

  /** Puts the marker on the map. It adds the marker at the first call. */
  pin(pair) {
    if (pair) this.marker?.setLngLat([ pair[1], pair[0] ]).addTo(this.map);
  }

  /**
   * GETs the lookup action, which finds a location and does not store it.
   * @param {object} query An address, or a pair of coordinates.
   * @param {string} [refusal] The message for a location that the server cannot find. Omit it for
   *   the background preview, which shows no message.
   * @returns {Promise<object|null>} The location, or null after a failure.
   */
  async read(query, refusal) {
    try {
      const response = await fetch(`${this.lookupUrlValue}?${new URLSearchParams(query)}`, {
        headers: { Accept: "application/json" }
      });

      if (!response.ok) {
        if (refusal) this.fail(refusal);
        return null;
      }

      return await response.json();
    } catch {
      if (refusal) this.fail(this.words("unreachable"));
      return null;
    }
  }

  /**
   * POSTs the save action, which is the one call here that writes.
   * @returns {Promise<object|null>} The stored location, or null if the code saved nothing.
   */
  async write(pair, refusal) {
    try {
      const response = await fetch(this.saveUrlValue, {
        method: "POST",
        headers: {
          "Content-Type": "application/x-www-form-urlencoded",
          Accept: "application/json",
          ...csrfHeader()
        },
        body: new URLSearchParams({ latitude: pair[0], longitude: pair[1] })
      });

      if (!response.ok) {
        this.fail(refusal);
        return null;
      }

      return await response.json();
    } catch {
      this.fail(this.words("unreachable_save"));
      return null;
    }
  }

  describe(place) {
    if (this.hasPlaceTarget) this.placeTarget.textContent = place;
  }

  /** Shows a failure as a toast, and puts the line below the heading back. */
  fail(message) {
    toast(message, "danger");
    this.report(this.sentence(this.changed));
  }

  report(message) {
    if (this.hasStatusTarget) this.statusTarget.textContent = message;
  }

  /**
   * Parses and rounds a pair of coordinates.
   * ⚠️ The code tests that each value is finite, and not that it is true. 0 is a real coordinate,
   * and the values come as strings that are empty when there is no stored location.
   * @returns {number[]|null} The rounded pair, or null if one of the two values is incorrect.
   */
  pair(latitude, longitude) {
    const [ lat, lng ] = [ Number(latitude), Number(longitude) ];
    if (latitude === "" || longitude === "") return null;
    if (!Number.isFinite(lat) || !Number.isFinite(lng)) return null;

    return [ this.round(lat), this.round(lng) ];
  }

  round(value) {
    return Number(Number(value).toFixed(PRECISION));
  }

  /**
   * @returns {string} The pair as a person reads it. Only the screen gets this accuracy: the save
   *   keeps PRECISION.
   */
  format(pair) {
    return pair.map((value) => Number(value.toFixed(DISPLAY_PRECISION))).join(", ");
  }
}
