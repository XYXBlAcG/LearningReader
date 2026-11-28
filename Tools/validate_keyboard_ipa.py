import argparse
import plistlib
import struct
from zipfile import ZipFile


def require(condition, message):
    if not condition:
        raise ValueError(message)


def check(path):
    app_path = "Payload/LearningReader.app/"
    keyboard_path = app_path + "PlugIns/MathKeyboardExtension.appex/"
    share_path = app_path + "PlugIns/ClassroomShare.appex/"
    with ZipFile(path) as archive:
        require(archive.testzip() is None, "IPA archive integrity check failed")
        require(len(archive.namelist()) == len(set(archive.namelist())), "Duplicate IPA entries")
        app = plistlib.loads(archive.read(app_path + "Info.plist"))
        keyboard = plistlib.loads(archive.read(keyboard_path + "Info.plist"))
        require(keyboard["CFBundleIdentifier"] == app["CFBundleIdentifier"] + ".MathKeyboard", "Keyboard identifier must derive from the app identifier")
        share = plistlib.loads(archive.read(share_path + "Info.plist"))
        require(share["CFBundleIdentifier"] == app["CFBundleIdentifier"] + ".ClassroomShare", "Wrong classroom share identifier")
        for info in (keyboard, share):
            for field in ("CFBundleShortVersionString", "CFBundleVersion", "MinimumOSVersion"):
                require(app.get(field) and app[field] == info.get(field), "Mismatched " + field)
        require(app.get("UIFileSharingEnabled") is True and app.get("LSSupportsOpeningDocumentsInPlace") is True,
                "The host must provide the local classroom inbox folder")
        classroom = share["NSExtension"]
        require(classroom["NSExtensionPointIdentifier"] == "com.apple.share-services", "Wrong classroom share extension point")
        require(classroom["NSExtensionPrincipalClass"] == "ClassroomShare.ClassroomShareViewController", "Wrong classroom share controller")
        rule = classroom["NSExtensionAttributes"]["NSExtensionActivationRule"]
        require(all(kind in rule for kind in ("public.image", "public.plain-text", "com.adobe.pdf", "public.presentation")),
                "Classroom share must handle photos, text and slides")
        extension = keyboard["NSExtension"]
        require(extension["NSExtensionPointIdentifier"] == "com.apple.keyboard-service", "Wrong extension point")
        require(extension["NSExtensionPrincipalClass"] == "MathKeyboardExtension.KeyboardViewController", "Wrong keyboard controller")
        attributes = extension["NSExtensionAttributes"]
        require(attributes["RequestsOpenAccess"] is True, "Keyboard must request full access for key clicks and shared layout")
        require(attributes["IsASCIICapable"] is True, "Keyboard does not advertise ASCII input")
        for prefix, info in [(app_path, app), (keyboard_path, keyboard), (share_path, share)]:
            with archive.open(prefix + info["CFBundleExecutable"]) as executable:
                require(struct.unpack("<II", executable.read(8)) == (0xFEEDFACF, 0x0100000C), "Expected arm64 Mach-O")
        require(not any("MathEditorUI.bundle" in name for name in archive.namelist()), "Unexpected MathKey preview resources")
        for info in (keyboard, share):
            print(f"{info['CFBundleDisplayName']} · {info['CFBundleIdentifier']} · arm64")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("ipa")
    check(parser.parse_args().ipa)
