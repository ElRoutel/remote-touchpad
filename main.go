/*
 *    Copyright (c) 2018-2019 Unrud <unrud@outlook.com>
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

package main

import (
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"errors"
	"flag"
	"fmt"
	"log"
	mathrand "math/rand"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/unrud/remote-touchpad/inputcontrol"
	"github.com/unrud/remote-touchpad/terminal"
	"golang.org/x/net/websocket"
)

const (
	defaultSecretLength     int           = 12
	authenticationRateLimit time.Duration = time.Second / 10
	authenticationRateBurst int           = 10
	challengeLength         int           = 12
	defaultBind             string        = ":47100"
	version                 string        = "1.5.6"
	prettyAppName           string        = "Remote Touchpad"
)

type config struct {
	UpdateRate       uint    `json:"updateRate"`
	ScrollSpeed      float64 `json:"scrollSpeed"`
	MoveSpeed        float64 `json:"moveSpeed"`
	MouseScrollSpeed float64 `json:"mouseScrollSpeed"`
	MouseMoveSpeed   float64 `json:"mouseMoveSpeed"`
	Hyprland         bool    `json:"hyprland"`
	// WorkspaceSwitch tells clients that the 'W' command exists, older
	// servers close the connection on commands they do not know
	WorkspaceSwitch bool `json:"workspaceSwitch"`
}

const (
	commandKeyboardText            byte = 't'
	commandKeyboardKey             byte = 'k'
	commandPointerScrollInProgress byte = 's'
	commandPointerScrollFinished   byte = 'S'
	commandPointerMove             byte = 'm'
	commandPointerButton           byte = 'b'
	commandWindowList              byte = 'w'
	commandWindowFocus             byte = 'f'
	commandBindList                byte = 'B'
	commandBindRun                 byte = 'x'
	commandWorkspaceNew            byte = 'n'
	commandFullscreen              byte = 'F'
	commandZoom                    byte = 'Z'
	commandWorkspaceSwitch         byte = 'W'
)

func isHyprlandCommand(commandWithArg string) bool {
	if len(commandWithArg) == 0 {
		return false
	}
	switch commandWithArg[0] {
	case commandWindowList, commandWindowFocus, commandBindList, commandBindRun, commandWorkspaceNew,
		commandFullscreen, commandZoom, commandWorkspaceSwitch:
		return true
	default:
		return false
	}
}

// processHyprlandCommand handles commands for the window and bind panels.
// binds holds the binds last sent to this client, only these can be run.
func processHyprlandCommand(ws *websocket.Conn, commandWithArg string, binds *[]hyprlandBind) error {
	arg := commandWithArg[1:]
	switch commandWithArg[0] {
	case commandWindowList:
		list, err := listWindows()
		if err != nil {
			return err
		}
		return websocket.JSON.Send(ws, list)
	case commandWindowFocus:
		return focusWindow(arg)
	case commandBindList:
		list, runnable, err := listBinds()
		if err != nil {
			return err
		}
		*binds = runnable
		return websocket.JSON.Send(ws, list)
	case commandBindRun:
		id, err := strconv.Atoi(arg)
		if err != nil {
			return err
		}
		if id < 0 || id >= len(*binds) {
			return errors.New("unknown bind")
		}
		return runBind((*binds)[id])
	case commandWorkspaceNew:
		if arg != "" {
			return errors.New("unexpected argument")
		}
		return newWorkspace()
	case commandFullscreen:
		if arg != "" {
			return errors.New("unexpected argument")
		}
		return toggleFullscreen()
	case commandZoom:
		switch arg {
		case "+":
			return zoom(true)
		case "-":
			return zoom(false)
		default:
			return errors.New("invalid zoom direction")
		}
	case commandWorkspaceSwitch:
		switch arg {
		case "+":
			return switchWorkspace(true)
		case "-":
			return switchWorkspace(false)
		default:
			return errors.New("invalid workspace direction")
		}
	default:
		panic("unreachable")
	}
}

func processCommand(controller inputcontrol.Controller, commandWithArg string) error {
	if len(commandWithArg) == 0 {
		return errors.New("empty command")
	}
	command := commandWithArg[0]
	arg := commandWithArg[1:]
	parseInts := func(s string, targets ...*int) error {
		parts := strings.Split(s, ";")
		if len(parts) != len(targets) {
			return errors.New("wrong number of arguments")
		}
		for i, part := range parts {
			var err error
			if *targets[i], err = strconv.Atoi(part); err != nil {
				return fmt.Errorf("argument %d: %w", i, err)
			}
		}
		return nil
	}
	switch command {
	case commandKeyboardText:
		if !utf8.ValidString(arg) {
			return errors.New("invalid utf-8")
		}
		return controller.KeyboardText(arg)
	case commandKeyboardKey:
		var key inputcontrol.Key
		if err := parseInts(arg, (*int)(&key)); err != nil {
			return err
		}
		if key < 0 || key >= inputcontrol.KeyLimit {
			return errors.New("unsupported key")
		}
		return controller.KeyboardKey(key)
	case commandPointerScrollInProgress, commandPointerScrollFinished, commandPointerMove:
		var x, y int
		if len(arg) != 0 {
			if err := parseInts(arg, &x, &y); err != nil {
				return err
			}
		}
		switch command {
		case commandPointerScrollInProgress:
			return controller.PointerScroll(x, y, false)
		case commandPointerScrollFinished:
			return controller.PointerScroll(x, y, true)
		case commandPointerMove:
			return controller.PointerMove(x, y)
		default:
			panic("unreachable")
		}
	case commandPointerButton:
		var button inputcontrol.PointerButton
		var pressed int
		if err := parseInts(arg, (*int)(&button), &pressed); err != nil {
			return err
		}
		if button < 0 || button >= inputcontrol.PointerButtonLimit {
			return errors.New("unsupported pointer button")
		}
		return controller.PointerButton(button, pressed != 0)
	default:
		return errors.New("unsupported command")
	}
}

type challenge struct {
	message, expectedResponse string
}

func (c challenge) verify(response string) bool {
	return c.expectedResponse == response
}

func authenticationChallengeGenerator(secret string, challenges chan<- challenge) {
	unsecureSource := mathrand.NewSource(time.Now().UnixNano())
	unsecureRand := mathrand.New(unsecureSource)
	b := make([]byte, challengeLength)
	for {
		if _, err := unsecureRand.Read(b[:]); err != nil {
			log.Fatal(err)
		}
		message := base64.StdEncoding.EncodeToString(b[:])
		mac := hmac.New(sha256.New, []byte(message))
		mac.Write([]byte(secret))
		challenges <- challenge{
			message:          message,
			expectedResponse: base64.StdEncoding.EncodeToString(mac.Sum(nil)),
		}
		time.Sleep(authenticationRateLimit)
	}
}

func secureRandBase64(length int) string {
	b := make([]byte, length)
	if _, err := rand.Read(b[:]); err != nil {
		log.Fatal(err)
	}
	return base64.StdEncoding.EncodeToString(b[:])
}

// savedSecret returns the secret saved in the user config directory,
// creating it on first use, so the address stays the same between runs.
func savedSecret() string {
	dir, err := os.UserConfigDir()
	if err != nil {
		log.Printf("secret not saved: %v", err)
		return secureRandBase64(defaultSecretLength)
	}
	dir = filepath.Join(dir, "remote-touchpad")
	path := filepath.Join(dir, "secret")
	if data, err := os.ReadFile(path); err == nil {
		if secret := strings.TrimSpace(string(data)); secret != "" {
			return secret
		}
	} else if !errors.Is(err, os.ErrNotExist) {
		log.Printf("secret not read: %v", err)
		return secureRandBase64(defaultSecretLength)
	}
	secret := secureRandBase64(defaultSecretLength)
	if err := os.MkdirAll(dir, 0o700); err != nil {
		log.Printf("secret not saved: %v", err)
		return secret
	}
	if err := os.WriteFile(path, []byte(secret+"\n"), 0o600); err != nil {
		log.Printf("secret not saved: %v", err)
	}
	return secret
}

func main() {
	terminal.SetTitle(prettyAppName)
	var bind, certFile, keyFile, secret string
	var showVersion bool
	var config config
	flag.BoolVar(&showVersion, "version", false, "show program's version number and exit")
	flag.StringVar(&bind, "bind", defaultBind, "bind server to [HOSTNAME]:PORT")
	flag.StringVar(&secret, "secret", "", "shared secret for client authentication (default: saved in the user config directory)")
	flag.StringVar(&certFile, "cert", "", "file containing TLS certificate")
	flag.StringVar(&keyFile, "key", "", "file containing TLS private key")
	flag.UintVar(&config.UpdateRate, "update-rate", 30, "number of updates per second")
	flag.Float64Var(&config.MoveSpeed, "move-speed", 1, "move speed multiplier")
	flag.Float64Var(&config.ScrollSpeed, "scroll-speed", 1, "scroll speed multiplier")
	flag.Float64Var(&config.MouseMoveSpeed, "mouse-move-speed", 1, "mouse move speed multiplier")
	flag.Float64Var(&config.MouseScrollSpeed, "mouse-scroll-speed", 1, "mouse scroll speed multiplier")
	flag.Parse()
	config.Hyprland = hyprlandAvailable()
	config.WorkspaceSwitch = config.Hyprland
	if showVersion {
		fmt.Println(version)
		return
	}
	if certFile != "" && keyFile == "" {
		log.Fatal("TLS private key file missing")
	}
	if certFile == "" && keyFile != "" {
		log.Fatal("TLS certificate file missing")
	}
	tls := certFile != "" && keyFile != ""
	if secret == "" {
		secret = savedSecret()
	}
	if len(inputcontrol.Controllers) == 0 {
		log.Fatal("compiled without controller")
	}
	var controller inputcontrol.Controller
	var controllerName string
	var platformErrs []error
	for _, controllerInfo := range inputcontrol.Controllers {
		controllerName = controllerInfo.Name
		var err error
		controller, err = controllerInfo.Init()
		if err == nil {
			break
		} else {
			wrappedErr := fmt.Errorf("%v controller: %w", controllerName, err)
			if _, ok := errors.AsType[*inputcontrol.UnsupportedPlatformError](err); ok {
				platformErrs = append(platformErrs, wrappedErr)
			} else {
				log.Fatal(wrappedErr)
			}
		}
	}
	if controller == nil {
		log.Fatal(fmt.Errorf("unsupported platform:\n%w", errors.Join(platformErrs...)))
	}
	defer controller.Close()
	authenticationChallenges := make(chan challenge, authenticationRateBurst)
	go authenticationChallengeGenerator(secret, authenticationChallenges)
	listener, err := net.Listen("tcp", bind)
	if err != nil {
		log.Fatal(err)
	}
	addr := listener.Addr().(*net.TCPAddr)
	host := ""
	bindHost, _, err := net.SplitHostPort(bind)
	if err != nil {
		log.Fatal(err)
	}
	for _, b := range addr.IP {
		if b != 0 {
			host = bindHost
			break
		}
	}
	if host == "" {
		host = findDefaultHost()
	}
	port := addr.Port
	mux := http.NewServeMux()
	mux.Handle("/", http.FileServer(http.FS(webdataFS)))
	mux.Handle("/ws", websocket.Handler(func(ws *websocket.Conn) {
		var message string
		challenge := <-authenticationChallenges
		websocket.Message.Send(ws, challenge.message)
		if err := websocket.Message.Receive(ws, &message); err != nil {
			return
		}
		if !challenge.verify(message) {
			return
		}
		websocket.JSON.Send(ws, config)
		var binds []hyprlandBind
		for {
			if err := websocket.Message.Receive(ws, &message); err != nil {
				return
			}
			if isHyprlandCommand(message) {
				if !config.Hyprland {
					return
				}
				if err := processHyprlandCommand(ws, message, &binds); err != nil {
					log.Print(fmt.Errorf("hyprland: %w", err))
					websocket.JSON.Send(ws, errorMessage{Error: err.Error()})
				}
				continue
			}
			if err := processCommand(controller, message); err != nil {
				log.Print(fmt.Errorf("%s controller: %w", controllerName, err))
				return
			}
		}
	}))
	domain := host
	if port != 80 && !tls || port != 443 && tls {
		domain = net.JoinHostPort(host, strconv.Itoa(port))
	}
	scheme := "http"
	if tls {
		scheme = "https"
	}
	url := fmt.Sprintf("%s://%s/#%s", scheme, domain, secret)
	fmt.Println(url)
	if qrCode, err := terminal.GenerateQRCode(url, terminal.SupportsColor(os.Stdout.Fd())); err == nil {
		fmt.Print(qrCode)
	} else {
		log.Printf("QR code error: %v", err)
	}
	fmt.Printf("Stream deck only: %s://%s/?deck#%s\n", scheme, domain, secret)
	if !tls {
		fmt.Println("▌   WARNING: TLS is not enabled    ▐")
		fmt.Println("▌Don't use in an untrusted network!▐")
	}
	if tls {
		err = http.ServeTLS(listener, mux, certFile, keyFile)
	} else {
		err = http.Serve(listener, mux)
	}
	log.Fatal(err)
}
