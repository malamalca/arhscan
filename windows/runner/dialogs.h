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
    const bool open = method == "open";
    const bool e57 = method == "e57";
    if (!open && !e57 && method != "ply") {
      result->NotImplemented();
      return;
    }
    wchar_t file[32768] = {};
    OPENFILENAMEW dialog{};
    dialog.lStructSize = sizeof(dialog);
    dialog.hwndOwner = owner;
    dialog.lpstrFile = file;
    dialog.nMaxFile = 32768;
    dialog.lpstrDefExt = open ? L"arhscan" : e57 ? L"e57" : L"ply";
    dialog.lpstrFilter = open ? L"Arhscan capture\0*.arhscan\0\0"
                       : e57 ? L"E57 point cloud\0*.e57\0\0"
                             : L"Binary PLY\0*.ply\0\0";
    dialog.Flags = OFN_EXPLORER | OFN_PATHMUSTEXIST | OFN_NOCHANGEDIR |
                   (open ? OFN_FILEMUSTEXIST : OFN_OVERWRITEPROMPT);
    if (open ? GetOpenFileNameW(&dialog) : GetSaveFileNameW(&dialog)) {
      result->Success(Value(Utf8FromUtf16(file)));
    } else if (CommDlgExtendedError()) {
      result->Error("dialog", "Windows could not open the file dialog.");
    } else {
      result->Success();
    }
  });
}
