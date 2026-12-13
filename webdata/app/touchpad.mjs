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

import {POINTER_BUTTON_LEFT, POINTER_BUTTON_MIDDLE, POINTER_BUTTON_RIGHT} from "./inputcontroller.mjs";
import * as compat from "./compat.mjs";

// [1 Touch, 2 Touches, 3 Touches, 4 Touches, 5 Touches] (as pixel)
const TOUCH_MOVE_THRESHOLD = [10, 15, 15, 20, 20];
// Distance three or four fingers must travel up or down for a swipe (as pixel)
const SWIPE_THRESHOLD = 50;
// Max time between two four-finger taps for a double tap (as milliseconds)
const MULTI_TAP_TIMEOUT = 400;
// Max time between consecutive touches for clicking or dragging (as milliseconds)
const TOUCH_TIMEOUT = 250;
// Max time between a tap and the next touch for dragging (as milliseconds)
const DRAG_TIMEOUT = 350;
// Time the button stays pressed after lifting the finger while dragging,
// to allow repositioning the finger (as milliseconds)
const DRAG_LOCK_TIMEOUT = 500;
// Time one still finger must rest on the pad to press and hold the left
// button (as milliseconds)
const HOLD_TIMEOUT = 500;
// Distance the finger may drift while resting for a hold (as pixel)
const HOLD_MOVE_THRESHOLD = 10;
const CLICK_VIBRATION_PATTERN = [10];
// [[pixel/second, multiplicator], ...]
const POINTER_ACCELERATION = [
    [0, 0],
    [87, 1],
    [173, 1],
    [553, 2],
];

const copyTouch = (touch, timeStamp) => ({
    identifier: touch.identifier,
    pageX: touch.pageX,
    pageXStart: touch.pageX,
    pageY: touch.pageY,
    pageYStart: touch.pageY,
    timeStamp: timeStamp,
});

const calculateAccelerationMult = (speed) => {
    for (let i = 0; i < POINTER_ACCELERATION.length; i += 1) {
        const s2 = POINTER_ACCELERATION[i][0];
        const a2 = POINTER_ACCELERATION[i][1];
        if (s2 <= speed) {
            continue;
        }
        if (i == 0) {
            return a2;
        }
        const s1 = POINTER_ACCELERATION[i - 1][0];
        const a1 = POINTER_ACCELERATION[i - 1][1];
        return ((speed - s1) / (s2 - s1)) * (a2 - a1) + a1;
    }
    if (POINTER_ACCELERATION.length > 0) {
        return POINTER_ACCELERATION[POINTER_ACCELERATION.length - 1][1];
    }
    return 1;
};

export default class Touchpad {
    #moveSpeed = 1;
    #scrollSpeed = 1;

    #moved = false;
    #startTimeStamp = 0;
    #lastEndTimeStamp = 0;
    #releasedCount = 0;
    #ongoingTouches = [];
    #dragging = false;
    #dragMoved = false;
    #draggingTimeout = null;
    #holdTimeout = null;
    #swiped = false;
    #lastFourFingerTapTimeStamp = -Infinity;
    #inputController;
    #checkAllowedCallback;
    #gestureCallback;

    // gestureCallback is called with "four-finger-double-tap",
    // "three-finger-swipe-up", "three-finger-swipe-down",
    // "four-finger-swipe-up" or "four-finger-swipe-down"
    constructor(inputController, checkAllowedCallback, gestureCallback = () => {}) {
        this.#inputController = inputController;
        this.#checkAllowedCallback = checkAllowedCallback;
        this.#gestureCallback = gestureCallback;
        document.addEventListener("touchstart", this.#handleTouchstart.bind(this));
        document.addEventListener("touchend", this.#handleTouchend.bind(this));
        document.addEventListener("touchcancel", this.#handleTouchend.bind(this));
        document.addEventListener("touchmove", this.#handleTouchmove.bind(this));
    }

    configure(config) {
        this.#moveSpeed = config.moveSpeed;
        this.#scrollSpeed = config.scrollSpeed;
    }

    #ongoingTouchIndexById(idToFind) {
        for (let i = 0; i < this.#ongoingTouches.length; i += 1) {
            if (this.#ongoingTouches[i].identifier == idToFind) {
                return i;
            }
        }
        return -1;
    }

    #handleDraggingTimeout() {
        this.#draggingTimeout = null;
        this.#dragMoved = false;
        this.#inputController.pointerButton(POINTER_BUTTON_LEFT, false);
    }

    #cancelHold() {
        if (this.#holdTimeout != null) {
            clearTimeout(this.#holdTimeout);
            this.#holdTimeout = null;
        }
    }

    // One finger rested long enough: press the left button and keep it
    // pressed, moving the finger now drags like the tap-and-drag gesture
    #handleHoldTimeout() {
        this.#holdTimeout = null;
        if (this.#ongoingTouches.length != 1 || this.#dragging) {
            return;
        }
        this.#dragging = true;
        this.#dragMoved = false;
        this.#inputController.pointerButton(POINTER_BUTTON_LEFT, true);
        compat.vibrate(CLICK_VIBRATION_PATTERN);
    }

    #handleTouchstart(event) {
        // Might get called multiple times for the same touches
        if (this.#ongoingTouches.length == 0) {
            this.#startTimeStamp = event.timeStamp;
            this.#moved = false;
            this.#swiped = false;
        }
        const touches = event.changedTouches;
        let foundTouch = false;
        for (let i = 0; i < touches.length; i += 1) {
            if (this.#ongoingTouches.length == 0 &&
                !this.#checkAllowedCallback(touches[i].target)) {
                continue;
            }
            foundTouch = true;
            const touch = copyTouch(touches[i], event.timeStamp);
            const idx = this.#ongoingTouchIndexById(touch.identifier);
            if (idx < 0) {
                this.#ongoingTouches.push(touch);
            } else {
                this.#ongoingTouches[idx] = touch;
            }
        }
        if (!foundTouch) {
            return;
        }
        // On iOS the browser's own click after a tap gives the haptic
        // feedback, preventing the default here would cancel it.
        // touch-action: none already stops scrolling and zooming.
        if (!compat.tapHaptics) {
            event.preventDefault();
        }
        this.#lastEndTimeStamp = 0;
        if (this.#draggingTimeout != null) {
            clearTimeout(this.#draggingTimeout);
            this.#draggingTimeout = null;
            this.#dragging = true;
        }
        // Only a single fresh finger can start a hold, a tap-and-drag
        // already holds the button
        this.#cancelHold();
        if (this.#ongoingTouches.length == 1 && !this.#dragging) {
            this.#holdTimeout = setTimeout(
                this.#handleHoldTimeout.bind(this), HOLD_TIMEOUT);
        }
        this.#inputController.pointerScroll(0, 0, true);
    }

    #handleTouchend(event) {
        const touches = event.changedTouches;
        let foundTouch = false;
        for (let i = 0; i < touches.length; i += 1) {
            const idx = this.#ongoingTouchIndexById(touches[i].identifier);
            if (idx < 0) {
                continue;
            }
            foundTouch = true;
            this.#ongoingTouches.splice(idx, 1);
            this.#releasedCount += 1;
        }
        if (!foundTouch) {
            return;
        }
        this.#cancelHold();
        // Let the browser's click through only for a one finger tap that
        // clicks, it toggles the hidden switch and vibrates on iOS
        let nativeClick = false;
        this.#lastEndTimeStamp = event.timeStamp;
        this.#inputController.pointerScroll(0, 0, true);
        if (this.#releasedCount > TOUCH_MOVE_THRESHOLD.length) {
            this.#moved = true;
        }
        if (this.#ongoingTouches.length == 0 && this.#releasedCount >= 1) {
            let endedDrag = false;
            if (this.#dragging) {
                this.#dragging = false;
                if (this.#dragMoved && this.#moved) {
                    // Keep the button pressed, the drag continues if the pad
                    // is touched again before the timeout
                    this.#draggingTimeout = setTimeout(
                        this.#handleDraggingTimeout.bind(this), DRAG_LOCK_TIMEOUT);
                } else {
                    // A tap ends the drag, a tap without dragging is a double click
                    endedDrag = this.#dragMoved;
                    this.#dragMoved = false;
                    // The tap that ends a drag is felt like a click too
                    nativeClick = endedDrag && compat.tapHaptics &&
                        this.#releasedCount == 1 && !this.#moved;
                    this.#inputController.pointerButton(POINTER_BUTTON_LEFT, false);
                }
            }
            if (!endedDrag && !this.#moved && this.#releasedCount == 4) {
                if (event.timeStamp - this.#lastFourFingerTapTimeStamp < MULTI_TAP_TIMEOUT) {
                    this.#lastFourFingerTapTimeStamp = -Infinity;
                    compat.vibrate(CLICK_VIBRATION_PATTERN);
                    this.#gestureCallback("four-finger-double-tap");
                } else {
                    this.#lastFourFingerTapTimeStamp = event.timeStamp;
                }
            } else if (!endedDrag && !this.#moved && this.#releasedCount <= 3 &&
                event.timeStamp - this.#startTimeStamp < TOUCH_TIMEOUT) {
                let button = 0;
                if (this.#releasedCount == 1) {
                    button = POINTER_BUTTON_LEFT;
                } else if (this.#releasedCount == 2) {
                    button = POINTER_BUTTON_RIGHT;
                } else if (this.#releasedCount == 3) {
                    button = POINTER_BUTTON_MIDDLE;
                }
                this.#inputController.pointerButton(button, true);
                if (compat.tapHaptics && this.#releasedCount == 1) {
                    nativeClick = true;
                } else {
                    compat.vibrate(CLICK_VIBRATION_PATTERN);
                }
                if (button == POINTER_BUTTON_LEFT) {
                    this.#draggingTimeout = setTimeout(
                        this.#handleDraggingTimeout.bind(this), DRAG_TIMEOUT);
                } else {
                    this.#inputController.pointerButton(button, false);
                }
            }
            this.#releasedCount = 0;
        }
        if (!nativeClick) {
            event.preventDefault();
        }
    }

    #handleTouchmove(event) {
        let sumX = 0;
        let sumY = 0;
        const touches = event.changedTouches;
        let foundTouch = false;
        for (let i = 0; i < touches.length; i += 1) {
            const idx = this.#ongoingTouchIndexById(touches[i].identifier);
            if (idx < 0) {
                continue;
            }
            foundTouch = true;
            if (this.#holdTimeout != null) {
                const drift = Math.sqrt(
                    Math.pow(touches[i].pageX - this.#ongoingTouches[idx].pageXStart, 2) +
                    Math.pow(touches[i].pageY - this.#ongoingTouches[idx].pageYStart, 2)
                );
                if (drift > HOLD_MOVE_THRESHOLD) {
                    this.#cancelHold();
                }
            }
            if (!this.#moved) {
                const dist = Math.sqrt(
                    Math.pow(touches[i].pageX - this.#ongoingTouches[idx].pageXStart, 2) +
                    Math.pow(touches[i].pageY - this.#ongoingTouches[idx].pageYStart, 2)
                );
                if (this.#ongoingTouches.length > TOUCH_MOVE_THRESHOLD.length ||
                    dist > TOUCH_MOVE_THRESHOLD[this.#ongoingTouches.length - 1] ||
                    event.timeStamp - this.#startTimeStamp >= TOUCH_TIMEOUT) {
                    this.#moved = true;
                }
            }
            const dx = touches[i].pageX - this.#ongoingTouches[idx].pageX;
            const dy = touches[i].pageY - this.#ongoingTouches[idx].pageY;
            const timeDelta = event.timeStamp - this.#ongoingTouches[idx].timeStamp;
            sumX += dx * calculateAccelerationMult(Math.abs(dx) / timeDelta * 1000);
            sumY += dy * calculateAccelerationMult(Math.abs(dy) / timeDelta * 1000);
            this.#ongoingTouches[idx].pageX = touches[i].pageX;
            this.#ongoingTouches[idx].pageY = touches[i].pageY;
            this.#ongoingTouches[idx].timeStamp = event.timeStamp;
        }
        if (!foundTouch) {
            return;
        }
        if (!compat.tapHaptics) {
            event.preventDefault();
        }
        if (this.#moved && event.timeStamp - this.#lastEndTimeStamp >= TOUCH_TIMEOUT) {
            if (this.#ongoingTouches.length == 1 || this.#dragging) {
                this.#dragMoved = this.#dragMoved || this.#dragging;
                this.#inputController.pointerMove(
                    sumX * this.#moveSpeed, sumY * this.#moveSpeed);
            } else if (this.#ongoingTouches.length == 2) {
                this.#inputController.pointerScroll(
                    -sumX * this.#scrollSpeed, -sumY * this.#scrollSpeed, false);
            }
        }
        this.#detectSwipe();
    }

    // Three or four fingers moving up or down together, once per gesture
    #detectSwipe() {
        const count = this.#ongoingTouches.length;
        if (this.#swiped || this.#dragging || (count != 3 && count != 4)) {
            return;
        }
        let dx = 0;
        let dy = 0;
        for (const touch of this.#ongoingTouches) {
            dx += touch.pageX - touch.pageXStart;
            dy += touch.pageY - touch.pageYStart;
        }
        dx /= count;
        dy /= count;
        if (Math.abs(dy) < SWIPE_THRESHOLD || Math.abs(dy) < Math.abs(dx)) {
            return;
        }
        this.#swiped = true;
        compat.vibrate(CLICK_VIBRATION_PATTERN);
        const fingers = count == 3 ? "three" : "four";
        this.#gestureCallback(`${fingers}-finger-swipe-${dy < 0 ? "up" : "down"}`);
    }
}
