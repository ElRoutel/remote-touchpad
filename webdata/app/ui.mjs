/*
 *    Copyright (c) 2018-2019, 2023 Unrud <unrud@outlook.com>
 *
 *    This file is part of Remote-Touchpad.
 *
 *    Remote-Touchpad is free software: you can redistribute it and/or modify
 *    it under the terms of the GNU General Public License as published by
 *    the Free Software Foundation, either version 3 of the License, or
 *    (at your option) any later version.
 *
 *    Remote-Touchpad is distributed in the hope that it will be useful,
 *    but WITHOUT ANY WARRANTY; without even the implied warranty of
 *    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 *    GNU General Public License for more details.
 *
 *    You should have received a copy of the GNU General Public License
 *    along with Remote-Touchpad.  If not, see <http://www.gnu.org/licenses/>.
 */

import Keyboard from "./keyboard.mjs";
import Mouse from "./mouse.mjs";
import Touchpad from "./touchpad.mjs";
import * as compat from "./compat.mjs";

const IGNORE_CLICK_AFTER_TOUCH_DURATION = 1000; // milliseconds
const CLICK_VIBRATION_PATTERN = [10];
const DECK_ITEMS_PER_PAGE = 8;
const WINDOWS_REFRESH_INTERVAL = 2000; // milliseconds
const ERROR_DURATION = 6000; // milliseconds
const HINT_DURATION = 3000; // milliseconds
// Holding this corner of the screen turns the black screen mode off
const BLACK_EXIT_CORNER_SIZE = 90; // pixels from the top right corner
const BLACK_EXIT_HOLD_DURATION = 800; // milliseconds
const BLACK_EXIT_MOVE_THRESHOLD = 20; // pixels

const buttons = document.querySelectorAll("button");
const scenes = document.querySelectorAll("body > .scene");
const openingScene = document.getElementById("opening");
const closedScene = document.getElementById("closed");
const padScene = document.getElementById("pad");
const keysScene = document.getElementById("keys");
const keysPages = keysScene.querySelectorAll(":scope > .page");
const textInputScene = document.getElementById("text-input");
const textInput = textInputScene.querySelector("textarea");
const mouseScene = document.getElementById("mouse");
const deckScene = document.getElementById("deck");
const deckTabButtons = deckScene.querySelectorAll(":scope > .tabs > button");
const deckCarousel = deckScene.querySelector(":scope > .carousel");
const deckDots = deckScene.querySelector(":scope > .dots");
const deckEmpty = deckScene.querySelector(":scope > .empty");
const showDeckButton = document.getElementById("show-deck");
const errorToast = document.getElementById("error");
const hintText = document.getElementById("hint");
const sendText = document.getElementById("send-text");
// With "?deck" in the address the page only shows the stream deck, for a
// second phone that stays on the windows and shortcuts
const deckOnly = new URLSearchParams(location.search).has("deck");

export default class UI {
    #activeScene = null;
    #keysActiveName = "";
    #ready = false;
    #closed = false;
    #ignoreClickUntilTimeStamp = Number.MIN_VALUE;
    #deckEnabled = false;
    #deckTab = null;
    #deckPageIndex = {windows: 0, binds: 0};
    #windows = [];
    #windowsJSON = "";
    #binds = [];
    #deckRefreshInterval = null;
    #errorTimeout = null;
    #hintTimeouts = [];
    #blackExitTimeout = null;
    #blackExitStart = null;
    #inputController;
    #mouse;
    #keyboard;
    #touchpad;

    constructor(inputController) {
        this.#inputController = inputController;
        deckScene.classList.toggle("only", deckOnly);
        deckCarousel.addEventListener("scroll", this.#handleDeckScroll.bind(this), {passive: true});
        this.#mouse = new Mouse(inputController, mouseScene);
        this.#keyboard = new Keyboard(inputController,
            () => this.#activeScene?.classList.contains("keyboard-input"));
        this.#touchpad = new Touchpad(inputController,
            (target) => target.classList.contains("touch-input"),
            this.#handleGesture.bind(this));
        document.addEventListener("mousedown", this.#handleMousedown.bind(this));
        document.addEventListener("touchend", this.#handleTouchend.bind(this));
        document.addEventListener("touchstart", this.#handleBlackExitTouchstart.bind(this), {passive: true});
        document.addEventListener("touchmove", this.#handleBlackExitTouchmove.bind(this), {passive: true});
        document.addEventListener("touchend", this.#cancelBlackExit.bind(this), {passive: true});
        document.addEventListener("touchcancel", this.#cancelBlackExit.bind(this), {passive: true});
        padScene.classList.toggle("black", localStorage.getItem("black-mode") == "1");
        textInput.addEventListener("input", () => { this.#updateTextInput(); });
        sendText.addEventListener("click", this.#handleSendText.bind(this));
        window.addEventListener("popstate", () => { this.#update(); });
        compat.addFullscreenchangeEventListener(() => { this.#update(); });
        compat.addPointerlockchangeEventListener(() => { this.#update(); });
        for (const button of buttons) {
            button.setAttribute("tabindex", "-1");
            button.addEventListener("click", this.#handleButtonClick.bind(this));
        }
        this.#update();
    }

   configure(config) {
        this.#mouse.configure(config);
        this.#keyboard.configure(config);
        this.#touchpad.configure(config);
        this.#deckEnabled = Boolean(config.hyprland);
        showDeckButton.classList.toggle("hidden", !this.#deckEnabled);
        if (!this.#closed) {
            this.#ready = true;
        }
        this.#update();
    }

    close() {
        this.#ready = false;
        this.#closed = true;
        this.#update();
    }

    #handleTouchend(event) {
        // HACK: event.preventDefault doesn't reliably stop click events in Firefox (112)
        this.#ignoreClickUntilTimeStamp = event.timeStamp + IGNORE_CLICK_AFTER_TOUCH_DURATION;
    }
    
    #handleMousedown(event) {
        if (this.#activeScene != mouseScene && event.buttons == 1 &&
            this.#ignoreClickUntilTimeStamp <= event.timeStamp &&
            event.target.classList.contains("mouse-input")) {
            compat.requestPointerLock(mouseScene);
        }
    }

    #updateTextInput(newValue = null) {
        if (newValue != null) {
            textInput.value = newValue;
        }
        sessionStorage.setItem("text-input", textInput.value);
        sendText.textContent = sendText.getAttribute(`data-${textInput.value ? "send" : "back"}-content`);
        textInput.focus();
    }

    // Gestures on the touchpad, only available with Hyprland
    #handleGesture(gesture) {
        if (!this.#deckEnabled) {
            return;
        }
        switch (gesture) {
        case "four-finger-double-tap":
            this.showDeck("windows");
            break;
        case "three-finger-swipe-up":
        case "three-finger-swipe-down":
            this.#inputController.fullscreenToggle();
            break;
        case "four-finger-swipe-up":
            this.#inputController.zoom(true);
            break;
        case "four-finger-swipe-down":
            this.#inputController.zoom(false);
            break;
        }
    }

    #handleButtonClick(event) {
        const button = event.currentTarget;
        button.classList.add("click");
        setTimeout(() => button.classList.remove("click"), 0);
        compat.vibrate(CLICK_VIBRATION_PATTERN);
    }

    #handleSendText() {
        if (textInput.value) {
            // normalize line endings
            const text = textInput.value.replace(/\r\n?/g, "\n");
            this.#inputController.keyboardText(text);
            this.#updateTextInput("");
        } else {
            history.back();
        }
    }

    #showScene(scene) {
        this.#activeScene = scene;
        if (compat.fullscreenElement() && !scene.classList.contains("allow-fullscreen")) {
            compat.exitFullscreen();
        }
        if (compat.pointerLockElement() && this.#activeScene != mouseScene) {
            compat.exitPointerLock();
        }
        textInput.value = "";
        if (scene == deckScene) {
            if (this.#deckRefreshInterval == null) {
                this.#refreshDeck();
                // Binds rarely change, they are only loaded when shown
                this.#deckRefreshInterval = setInterval(() => {
                    if (this.#deckTab == "windows") {
                        this.#inputController.windowList();
                    }
                }, WINDOWS_REFRESH_INTERVAL);
            }
        } else if (this.#deckRefreshInterval != null) {
            clearInterval(this.#deckRefreshInterval);
            this.#deckRefreshInterval = null;
        }
        for (const otherScene of scenes) {
            otherScene.classList.toggle("hidden", otherScene != scene);
        }
    }

    setKeysPage(index, relative = false) {
        if (relative) {
            for (let i = 0; i < keysPages.length && keysPages[i].classList.contains("hidden");
                 i += 1, index += 1);
        }
        index = ((index % keysPages.length) + keysPages.length) % keysPages.length;
        sessionStorage.setItem(this.#keysActiveName, index);
        for (let i = 0; i < keysPages.length; i += 1) {
            keysPages[i].classList.toggle("hidden", i != index);
        }
    }

    showKeys(name = "", defaultPageIndex = 0) {
        this.#showScene(keysScene);
        this.#keysActiveName = "keys" + (name ? ":" + name : "");
        let pageIndex = parseInt(sessionStorage.getItem(this.#keysActiveName));
        if (isNaN(pageIndex)) {
            pageIndex = defaultPageIndex;
        }
        this.setKeysPage(pageIndex);
        if (history.state != this.#keysActiveName) {
            history.pushState(this.#keysActiveName, "");
        }
    }

    showDeck(tab = null) {
        if (tab != null) {
            sessionStorage.setItem("deck-tab", tab);
        }
        const newTab = sessionStorage.getItem("deck-tab") == "binds" ? "binds" : "windows";
        const tabChanged = newTab != this.#deckTab;
        this.#deckTab = newTab;
        for (const button of deckTabButtons) {
            button.classList.toggle("selected", button.dataset.tab == this.#deckTab);
        }
        if (tabChanged) {
            this.#renderDeck();
        }
        if (this.#activeScene != deckScene) {
            this.#showScene(deckScene);
            this.setDeckPage(this.#deckPageIndex[this.#deckTab], false);
        } else if (tabChanged) {
            this.#refreshDeck();
        }
        if (history.state != "deck") {
            if (deckOnly) {
                history.replaceState("deck", "");
            } else {
                history.pushState("deck", "");
            }
        }
    }

    #refreshDeck() {
        if (this.#deckTab == "windows") {
            this.#inputController.windowList();
        } else {
            this.#inputController.bindList();
        }
    }

    #deckItems() {
        if (this.#deckTab == "windows") {
            return [...this.#windows.map((win) => ({
                lines: [win.class || win.title, win.title, `Workspace ${win.workspace}`],
                active: win.focused,
                onTap: () => {
                    this.#inputController.windowFocus(win.address);
                    this.#leaveDeck();
                },
            })), {
                lines: ["+", "New workspace"],
                className: "add",
                onTap: () => {
                    this.#inputController.workspaceNew();
                    this.#leaveDeck();
                },
            }];
        }
        return this.#binds.map((bind) => ({
            lines: [bind.label, bind.keys],
            active: false,
            onTap: () => this.#inputController.bindRun(bind.id),
        }));
    }

    // After a window card the touchpad comes back, unless the page is
    // only the stream deck
    #leaveDeck() {
        if (deckOnly) {
            this.#inputController.windowList();
        } else {
            history.back();
        }
    }

    // Scroll the carousel to a page
    setDeckPage(index, smooth = true) {
        const pageCount = deckCarousel.childElementCount;
        index = Math.max(0, Math.min(index, pageCount - 1));
        this.#deckPageIndex[this.#deckTab] = index;
        this.#updateDeckDots();
        deckCarousel.scrollTo({left: index * deckCarousel.clientWidth, behavior: smooth ? "smooth" : "instant"});
    }

    #handleDeckScroll() {
        const width = deckCarousel.clientWidth;
        if (width <= 0 || deckCarousel.childElementCount == 0) {
            return;
        }
        const index = Math.round(deckCarousel.scrollLeft / width);
        if (index != this.#deckPageIndex[this.#deckTab]) {
            this.#deckPageIndex[this.#deckTab] = index;
            this.#updateDeckDots();
        }
    }

    #updateDeckDots() {
        const index = this.#deckPageIndex[this.#deckTab];
        for (const [i, dot] of [...deckDots.children].entries()) {
            dot.classList.toggle("selected", i == index);
        }
    }

    #renderDeck() {
        const items = this.#deckItems();
        deckEmpty.textContent = this.#deckTab == "windows" ? "No windows" : "No shortcuts";
        deckEmpty.classList.toggle("hidden", items.length > 0);
        const pages = [];
        const dots = [];
        for (let start = 0; start < items.length; start += DECK_ITEMS_PER_PAGE) {
            const page = document.createElement("div");
            page.className = "page";
            for (const item of items.slice(start, start + DECK_ITEMS_PER_PAGE)) {
                const button = document.createElement("button");
                button.setAttribute("tabindex", "-1");
                button.classList.toggle("active", Boolean(item.active));
                if (item.className) {
                    button.classList.add(item.className);
                }
                for (const [i, line] of item.lines.entries()) {
                    const element = document.createElement(["strong", "span", "small"][i]);
                    element.textContent = line;
                    button.append(element);
                }
                button.addEventListener("click", this.#handleButtonClick.bind(this));
                button.addEventListener("click", item.onTap);
                page.append(button);
            }
            pages.push(page);
            const dot = document.createElement("span");
            const pageIndex = dots.length;
            dot.addEventListener("click", () => this.setDeckPage(pageIndex));
            dots.push(dot);
        }
        deckCarousel.replaceChildren(...pages);
        deckDots.replaceChildren(...dots);
        deckDots.classList.toggle("hidden", pages.length <= 1);
        this.setDeckPage(this.#deckPageIndex[this.#deckTab], false);
    }

    updateWindows(windows) {
        const windowsJSON = JSON.stringify(windows);
        if (windowsJSON == this.#windowsJSON) {
            return;
        }
        this.#windows = windows;
        this.#windowsJSON = windowsJSON;
        if (this.#deckTab == "windows") {
            this.#renderDeck();
        }
    }

    updateBinds(binds) {
        this.#binds = binds;
        if (this.#deckTab == "binds") {
            this.#renderDeck();
        }
    }

    setBlackMode(enabled) {
        padScene.classList.toggle("black", enabled);
        localStorage.setItem("black-mode", enabled ? "1" : "0");
        if (enabled) {
            this.#showHint("Mantén presionada la esquina superior derecha para salir");
        } else {
            this.#showHint("");
        }
    }

    #showHint(message) {
        for (const timeout of this.#hintTimeouts) {
            clearTimeout(timeout);
        }
        hintText.textContent = message;
        hintText.classList.remove("fade");
        hintText.classList.toggle("hidden", !message);
        if (message) {
            this.#hintTimeouts = [
                setTimeout(() => hintText.classList.add("fade"), HINT_DURATION),
                setTimeout(() => hintText.classList.add("hidden"), HINT_DURATION + 1000),
            ];
        }
    }

    #handleBlackExitTouchstart(event) {
        if (!padScene.classList.contains("black") || this.#activeScene != padScene ||
            event.touches.length != 1) {
            this.#cancelBlackExit();
            return;
        }
        const touch = event.touches[0];
        if (touch.clientX < window.innerWidth - BLACK_EXIT_CORNER_SIZE ||
            touch.clientY > BLACK_EXIT_CORNER_SIZE) {
            return;
        }
        this.#cancelBlackExit();
        this.#blackExitStart = {x: touch.clientX, y: touch.clientY};
        this.#blackExitTimeout = setTimeout(() => {
            this.#blackExitTimeout = null;
            this.#blackExitStart = null;
            this.setBlackMode(false);
            compat.vibrate(CLICK_VIBRATION_PATTERN);
        }, BLACK_EXIT_HOLD_DURATION);
    }

    #handleBlackExitTouchmove(event) {
        if (this.#blackExitStart == null) {
            return;
        }
        const touch = event.touches[0];
        if (event.touches.length != 1 ||
            Math.hypot(touch.clientX - this.#blackExitStart.x,
                       touch.clientY - this.#blackExitStart.y) > BLACK_EXIT_MOVE_THRESHOLD) {
            this.#cancelBlackExit();
        }
    }

    #cancelBlackExit() {
        if (this.#blackExitTimeout != null) {
            clearTimeout(this.#blackExitTimeout);
            this.#blackExitTimeout = null;
        }
        this.#blackExitStart = null;
    }

    showError(message) {
        errorToast.textContent = message;
        errorToast.classList.remove("hidden");
        clearTimeout(this.#errorTimeout);
        this.#errorTimeout = setTimeout(() => errorToast.classList.add("hidden"), ERROR_DURATION);
    }

    showTextInput() {
        this.#showScene(textInputScene);
        this.#updateTextInput(sessionStorage.getItem("text-input") || "");
        if (history.state != "text-input") {
            history.pushState("text-input", "");
        }
    }

    toggleFullscreen() {
        if (compat.fullscreenElement()) {
            compat.exitFullscreen();
        } else {
            compat.requestFullscreen(document.documentElement, {navigationUI: "hide"});
        }
    }

    #update() {
        const fullscreenEnabled = compat.fullscreenEnabled();
        for (const element of document.querySelectorAll(".visble-if-fullscreen-enabled")) {
            element.classList.toggle("hidden", !fullscreenEnabled);
        }
        if (!this.#ready) {
            this.#showScene(this.#closed ? closedScene : openingScene);
        } else if (deckOnly && this.#deckEnabled) {
            this.showDeck();
        } else if (compat.pointerLockElement()) {
            this.#showScene(mouseScene);
        } else if ((history.state || "").split(":")[0] == "keys") {
            this.showKeys(history.state.substr("keys:".length));
        } else if (history.state == "text-input") {
            this.showTextInput();
        } else if (history.state == "deck" && this.#deckEnabled) {
            this.showDeck();
        } else {
            this.#showScene(padScene);
        }
    }
}
