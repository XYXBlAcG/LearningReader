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
    with ZipFile(path) as archive:
        require(archive.testzip() is None, "IPA archive integrity check failed")
        require(len(archive.namelist()) == len(set(archive.namelist())), "Duplicate IPA entries")
        app = plistlib.loads(archive.read(app_path + "Info.plist"))
        keyboard = plistlib.loads(archive.read(keyboard_path + "Info.plist"))
        require(keyboard["CFBundleIdentifier"] == app["CFBundleIdentifier"] + ".MathKeyboard", "Keyboard identifier must derive from the app identifier")
        for field in ("CFBundleShortVersionString", "CFBundleVersion", "MinimumOSVersion"):
            require(app.get(field) and app[field] == keyboard.get(field), "Mismatched " + field)
        extension = keyboard["NSExtension"]
        require(extension["NSExtensionPointIdentifier"] == "com.apple.keyboard-service", "Wrong extension point")
        require(extension["NSExtensionPrincipalClass"] == "MathKeyboardExtension.KeyboardViewController", "Wrong keyboard controller")
        attributes = extension["NSExtensionAttributes"]
        require(attributes["RequestsOpenAccess"] is False, "Keyboard requests full access")
        require(attributes["IsASCIICapable"] is True, "Keyboard does not advertise ASCII input")
        for prefix, info in [(app_path, app), (keyboard_path, keyboard)]:
            with archive.open(prefix + info["CFBundleExecutable"]) as executable:
                require(struct.unpack("<II", executable.read(8)) == (0xFEEDFACF, 0x0100000C), "Expected arm64 Mach-O")
        require(not any("MathEditorUI.bundle" in name for name in archive.namelist()), "Unexpected MathKey preview resources")
        print(f"{keyboard['CFBundleDisplayName']} · {keyboard['CFBundleIdentifier']} · arm64")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("ipa")
    check(parser.parse_args().ipa)
