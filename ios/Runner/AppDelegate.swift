import Flutter
import UIKit
import AuthenticationServices

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate,
  ASWebAuthenticationPresentationContextProviding {
  private var aniListBrowser: ASWebAuthenticationSession?
  private var aniListAnchor: UIWindow?

  func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
    return aniListAnchor ?? UIWindow()
  }

  private func connectAniList(_ args: Any?, result: @escaping FlutterResult) {
    guard aniListBrowser == nil,
          let state = args as? String, !state.isEmpty,
          let anchor = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .filter({ $0.activationState == .foregroundActive })
            .flatMap({ $0.windows }).first(where: { $0.isKeyWindow })
    else {
      result(FlutterError(code: "unavailable", message: nil, details: nil))
      return
    }

    let scheme = "io.github.brainer00.mangabaka-ios"
    let browser = ASWebAuthenticationSession(
      url: Self.aniListAuthorizationURL(state: state),
      callbackURLScheme: scheme
    ) {
      [weak self] callback, error in
      DispatchQueue.main.async {
        self?.aniListBrowser = nil
        self?.aniListAnchor = nil
        if let error = error as? ASWebAuthenticationSessionError, error.code == .canceledLogin {
          result(nil)
        } else if let callback = callback,
                  callback.scheme == scheme, callback.host == "anilistredirect",
                  callback.path.isEmpty, callback.query == nil, callback.user == nil,
                  callback.password == nil, callback.port == nil {
          result(callback.absoluteString)
        } else if callback != nil {
          result(FlutterError(code: "invalid_callback", message: nil, details: nil))
        } else {
          result(FlutterError(code: "browser_failed", message: nil, details: nil))
        }
      }
    }
    onAniListBrowserStart(browser, anchor: anchor, result: result)
  }

  static func aniListAuthorizationURL(state: String) -> URL {
    var authorization = URLComponents(string: "https://anilist.co/api/v2/oauth/authorize")!
    // AniList's implicit grant uses the callback registered for this client.
    authorization.queryItems = [
      URLQueryItem(name: "client_id", value: "59718"),
      URLQueryItem(name: "response_type", value: "token"),
      URLQueryItem(name: "state", value: state),
    ]
    return authorization.url!
  }

  private func onAniListBrowserStart(_ browser: ASWebAuthenticationSession, anchor: UIWindow, result: @escaping FlutterResult) {
    browser.presentationContextProvider = self
    browser.prefersEphemeralWebBrowserSession = true
    aniListAnchor = anchor
    aniListBrowser = browser
    if !browser.start() {
      aniListBrowser = nil
      aniListAnchor = nil
      result(FlutterError(code: "unavailable", message: nil, details: nil))
    }
  }
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let aniList = FlutterMethodChannel(
      name: "eirenyu/anilist_auth",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    aniList.setMethodCallHandler { [weak self] call, result in
      DispatchQueue.main.async {
        switch call.method {
        case "authorize":
          self?.connectAniList(call.arguments, result: result)
        case "cancel":
          self?.aniListBrowser?.cancel()
          result(nil)
        default:
          result(FlutterMethodNotImplemented)
        }
      }
    }
    let names: Set<String> = [
      "IconEmerald", "IconAmber", "IconOrange", "IconRose",
      "IconPink", "IconViolet", "IconBlue", "IconCyan",
      "IconTeal", "IconLime", "IconTwilightLavender", "IconHorizonBlue",
      "IconCrimsonLight", "IconForest", "IconSilver", "IconGraphite",
      "IconMauve", "IconCatppuccinViolet", "IconDraculaLavender", "IconNordFrost",
      "IconNordBlue", "IconDeepRose", "IconStrawberry", "IconTakoPeach",
      "IconTakoPlum", "IconBurntOrange", "IconAppleGreen", "IconOlive",
      "IconDeepTeal", "IconTidalSky", "IconDeepBlue", "IconLavenderViolet"
    ]
    let channel = FlutterMethodChannel(
      name: "eirenyu/home_icon",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    channel.setMethodCallHandler { call, result in
      DispatchQueue.main.async {
        let application = UIApplication.shared
        switch call.method {
        case "supported":
          result(application.supportsAlternateIcons)
        case "current":
          result(application.alternateIconName)
        case "set":
          guard application.supportsAlternateIcons else {
            result(FlutterError(code: "unsupported", message: "Alternate icons unavailable", details: nil))
            return
          }
          let name = call.arguments as? String
          guard call.arguments == nil || call.arguments is NSNull || (name != nil && names.contains(name!)) else {
            result(FlutterError(code: "invalid_icon", message: "Unknown icon", details: nil))
            return
          }
          application.setAlternateIconName(name) { error in
            DispatchQueue.main.async {
              if let error = error {
                result(FlutterError(code: "icon_change_failed", message: error.localizedDescription, details: nil))
              } else {
                result(nil)
              }
            }
          }
        default:
          result(FlutterMethodNotImplemented)
        }
      }
    }
  }
}
