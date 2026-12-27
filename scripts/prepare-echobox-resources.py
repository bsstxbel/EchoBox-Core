#!/usr/bin/env python3
"""Generate the RC003 bundle's identity and localized resources from a public checkout."""
import json
from pathlib import Path
import plistlib
import re
import subprocess
import sys

LOCALES = ("zh-Hans", "en")
CONFIGURATION_TYPE = "local.xiaomi.bluetoothremote.configuration"
# Exclude unused screens, including their links, from the bundle.
EXCLUDED = (
    "share.", "connection.watch.", "onboarding.voice_test.configuration.sayall_audio_output",
    "about.support.", "about.update.", "about.release", "community.", "membership.",
    "connection.phone.", "connection.web.", "connection.approval.", "connection.trusted_devices.",
    "siri_remote.", "chromecast.", "apple_remote.", "phone_remote.", "web_remote.",
    "onboarding.apple_companion.", "onboarding.iphone_remote.", "onboarding.web_remote.",
    "onboarding.control_source.", "onboarding.control_method.", "onboarding.controls.",
    "remote.card.install.", "button_mapping.profile.membership.", "settings.section.membership",
    "remote.device.model.rc001", "audio.virtual_mic.guide.download", "about.preferences.app_icon",
    "button_mapping.profile.edit.help_locked",
)
UNSUPPORTED = re.compile(
    r"会员|无线麦|开通权益|SayAll|HD838A|membership|\bPlus\b|苹果遥控器|Apple Remote|Siri Remote|"
    r"Chromecast|Apple Watch|微信小程序|App Store|GitHub|使用教程|\btutorial\b", re.I,
)
REPLACEMENTS = {
    "app.name": ("回声盒", "EchoBox"),
    "permission.helper.product": ("回声盒", "EchoBox"),
    "permission.guide.scope.body": (
        "回声盒使用辅助功能执行按键动作、聚焦输入框和移动选框。只有在「回声」中开启记录后，才会按所选范围保存转写。",
        "EchoBox uses Accessibility to send shortcuts, focus text fields and navigate controls. Transcripts are saved only when you enable history in Echo and only within your selected scope.",
    ),
    "audio.virtual_mic.guide.title": ("设置虚拟麦克风", "Set Up a Virtual Microphone"),
    "audio.virtual_mic.guide.install": (
        "1. 使用已有的双声道虚拟麦克风，或先安装 BlackHole 2ch。",
        "1. Use an existing compatible virtual microphone or install BlackHole 2ch.",
    ),
    "audio.virtual_mic.guide.refresh": (
        "2. 点按「刷新音频设备」，在「输出设备」中选择虚拟麦克风。",
        "2. Click Refresh Devices and choose the virtual microphone as the output.",
    ),
    "audio.virtual_mic.guide.select": (
        "3. 在语音工具中选择同一个麦克风。系统中的设备名称可能不同。",
        "3. Choose the same input in your voice tool. The device name in macOS may differ.",
    ),
    "audio.mac_microphone.error.output_unavailable": (
        "请先选择可用的双声道虚拟麦克风。", "Choose an available two-channel virtual microphone first.",
    ),
    "voice_input.steps.microphone": (
        "在**「%@」**里选择与「连接」页相同的**虚拟麦克风**",
        "In **%@**, select the **virtual microphone** you chose in Connect",
    ),
    "voice_input.steps.microphone.other": (
        "在语音工具中选择与「连接」页相同的**虚拟麦克风**",
        "Select the same **virtual microphone** in your voice tool and in Connect",
    ),
    "onboarding.voice_tool.guide.open_other.detail": (
        "在语音输入工具中选择对应的虚拟麦克风。", "Choose the matching virtual microphone in your dictation app.",
    ),
    "onboarding.voice_tool.guide.screenshot.vokie_step_2": (
        "在 Vokie 的「通用」中选择与「连接」页相同的麦克风。", "In Vokie’s General settings, choose the microphone selected in Connect.",
    ),
    "configuration.import.drop_detail": (
        "支持 .echobox、.json 和旧版备份", "Drop an .echobox file, a JSON file or an older backup.",
    ),
    "configuration.import.drop_unsupported": (
        "请拖入 .echobox、.json 或旧版备份文件。", "Use an .echobox file, a JSON file or a compatible older backup.",
    ),
    "statistics.transcripts.agent_access.error.configuration_conflict": (
        "%@ 已有同名的历史记录服务。请先检查现有配置。", "%@ already has a history server with this name. Check its configuration first.",
    ),
    "statistics.transcripts.agent_access.error.remove_configuration": (
        "已撤销 %@ 的访问权限。请在客户端中移除原来的历史记录服务。", "Access for %@ was revoked. Remove the old history server in the client.",
    ),
}


def read_strings(path):
    return json.loads(subprocess.check_output(["/usr/bin/plutil", "-convert", "json", "-o", "-", path]))


def write_strings(path, values):
    def quote(text):
        return json.dumps(text, ensure_ascii=False)
    path.write_text("".join(f"{quote(k)} = {quote(v)};\n" for k, v in sorted(values.items())))
    if read_strings(path) != values:
        raise ValueError(f"Invalid strings in {path.name}")


def localized_copy(source, destination):
    tables = [read_strings(source / (locale + ".lproj") / "Localizable.strings") for locale in LOCALES]
    if set(tables[0]) != set(tables[1]):
        raise ValueError("The two languages must provide matching keys")
    for index, table in enumerate(tables):
        product = REPLACEMENTS["app.name"][index]
        for key, value in table.items():
            if key in REPLACEMENTS:
                table[key] = REPLACEMENTS[key][index]
            elif key == "statistics.transcripts.agent_access.install_prompt":
                table[key] = value.replace("（sayall_history）", "").replace(" (sayall_history)", "").replace(
                    "mcpServers.sayall_history", "mcpServers"
                ).replace("sayall_history", "MCP")
            elif key.startswith(("onboarding.audio.", "onboarding.recovery.audio.")):
                table[key] = value.replace("SayAll", ("虚拟麦克风", "a virtual microphone")[index])
            else:
                table[key] = value.replace("无线麦 SayAll", product).replace("无线麦SayAll", product).replace("SayAll", product)
    removed = {
        key for key in tables[0] if key.startswith(EXCLUDED)
        or any(word in key for word in ("membership", "siri_remote", "chromecast", "apple_remote", ".plus_required"))
        or any(UNSUPPORTED.search(table[key]) for table in tables)
    }
    for index, (locale, table) in enumerate(zip(LOCALES, tables)):
        directory = destination / (locale + ".lproj")
        directory.mkdir(exist_ok=True, parents=True)
        values = {key: value for key, value in table.items() if key not in removed}
        if set(REPLACEMENTS) - values.keys():
            raise ValueError(f"Missing RC003 strings: {sorted(set(REPLACEMENTS) - values.keys())}")
        write_strings(directory / "Localizable.strings", values)
        product = REPLACEMENTS["app.name"][index]
        write_strings(directory / "InfoPlist.strings", {
            "CFBundleName": product,
            "CFBundleDisplayName": product,
            "NSBluetoothAlwaysUsageDescription": (
                "连接小米蓝牙遥控器 2 Pro，接收按键和语音。",
                "Connect to the Xiaomi Bluetooth Remote 2 Pro to receive button presses and audio.",
            )[index],
            "NSAppleEventsUsageDescription": (
                "按你的按键设置，通过系统事件切换深色与浅色外观。",
                "Use System Events to switch appearance when requested.",
            )[index],
            "NSMicrophoneUsageDescription": (
                "选择使用 Mac 麦克风时采集语音。", "Capture your voice when you select the Mac microphone.",
            )[index],
        })
        glossary = (source / directory.name / "Glossary.md").read_text().replace(
            "SayAll / MiRemoteV 2ch", ("双声道虚拟麦克风", "Two-channel virtual microphone")[index])
        (directory / "Glossary.md").write_text(glossary)
        print(f"{locale}: {len(values)} UI strings")


def app_info(source, version, build):
    info = plistlib.loads((source / "Info.plist").read_bytes())
    for key in list(info):
        if key.startswith("SU") or key in (
            "CFBundleURLTypes", "HardwareAnnouncementURL", "NSBonjourServices", "NSLocalNetworkUsageDescription",
            "UTImportedTypeDeclarations",
        ):
            del info[key]
    info.update(
        CFBundleName="回声盒",
        CFBundleDisplayName="回声盒",
        CFBundleIconFile="XiaomiRemote",
        CFBundleIdentifier="local.xiaomi.bluetoothremote",
        CFBundleShortVersionString=version,
        CFBundleVersion=build,
        LSMinimumSystemVersion="14.0",
        NSAppleEventsUsageDescription="按你的按键设置，通过系统事件切换深色与浅色外观。",
        NSMicrophoneUsageDescription="选择使用 Mac 麦克风时采集语音。",
        NSBluetoothAlwaysUsageDescription="连接小米蓝牙遥控器 2 Pro，接收按键和语音。",
        CFBundleDocumentTypes=[{
            "CFBundleTypeName": "EchoBox Configuration", "CFBundleTypeRole": "Viewer",
            "LSHandlerRank": "Owner", "LSItemContentTypes": [CONFIGURATION_TYPE],
        }],
        UTExportedTypeDeclarations=[{
            "UTTypeIdentifier": CONFIGURATION_TYPE,
            "UTTypeDescription": "EchoBox Configuration",
            "UTTypeConformsTo": ["public.data"],
            "UTTypeTagSpecification": {
                "public.filename-extension": ["echobox"],
                "public.mime-type": "application/x-echobox",
            },
        }],
    )
    return info


if __name__ == "__main__":
    source, contents = map(Path, sys.argv[1:3])
    localized_copy(source, contents / "Resources")
    (contents / "Info.plist").write_bytes(plistlib.dumps(app_info(source, sys.argv[3], sys.argv[4])))
