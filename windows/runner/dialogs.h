#pragma once
#include <commdlg.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include "utils.h"
#pragma comment(lib, "comdlg32.lib")

inline void RegisterDialogs(flutter::BinaryMessenger* messenger, HWND owner) {
  using Value = flutter::EncodableValue;
  flutter::MethodChannel<Value> channel(
      messenger, "arhscan/dialogs", &flutter::StandardMethodCodec::GetInstance());
  channel.SetMethodCallHandler([owner](const auto& call, auto result) {
    auto method = call.method_name();
    const bool multiple = method == "scans";
    const bool open = method == "open" || multiple;
    const bool e57 = method == "e57";
    const bool report = method == "json";
    if (!open && !e57 && !report && method != "ply") {
      result->NotImplemented();
      return;
    }
    wchar_t file[32768] = {};
    OPENFILENAMEW dialog{};
    dialog.lStructSize = sizeof(dialog);
    dialog.hwndOwner = owner;
    dialog.lpstrFile = file;
    dialog.nMaxFile = 32768;
    dialog.lpstrDefExt = open ? L"arhscan" : e57 ? L"e57" : report ? L"json" : L"ply";
    dialog.lpstrFilter = open ? L"LidarScan capture\0*.arhscan\0\0"
                       : e57 ? L"E57 point cloud\0*.e57\0\0"
                       : report ? L"Alignment report\0*.json\0\0"
                             : L"Binary PLY\0*.ply\0\0";
    dialog.Flags = OFN_EXPLORER | OFN_PATHMUSTEXIST | OFN_NOCHANGEDIR |
                   (open ? OFN_FILEMUSTEXIST : OFN_OVERWRITEPROMPT);
    if (multiple) dialog.Flags |= OFN_ALLOWMULTISELECT;
    if (open ? GetOpenFileNameW(&dialog) : GetSaveFileNameW(&dialog)) {
      if (multiple) {
        flutter::EncodableList paths;
        const wchar_t* name = file + wcslen(file) + 1;
        if (name >= file + dialog.nMaxFile || !*name) {
          paths.emplace_back(Utf8FromUtf16(file));
        } else {
          while (*name) {
            std::wstring path = std::wstring(file) + L"\\" + name;
            paths.emplace_back(Utf8FromUtf16(path.c_str()));
            name += wcslen(name) + 1;
          }
        }
        result->Success(Value(paths));
      } else {
        result->Success(Value(Utf8FromUtf16(file)));
      }
    } else if (CommDlgExtendedError()) {
      result->Error("dialog", "Windows could not open the file dialog.");
    } else {
      result->Success();
    }
  });
}
