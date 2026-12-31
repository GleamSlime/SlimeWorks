// TSF 显示属性提供者（可选能力）：为未上屏的组合文本提供虚线点状下划线属性
#pragma once

#include <windows.h>
#include <objbase.h>
#include <msctf.h>

namespace slimeworks {

/// 返回引用计数为 1 的显示属性信息对象；调用方负责 Release。
ITfDisplayAttributeInfo* CreateSlimeWorksDisplayAttributeInfo();

/// 返回引用计数为 1、仅含上述单个元素的枚举器；调用方负责 Release。
IEnumTfDisplayAttributeInfo* CreateSlimeWorksDisplayAttributeEnumerator();

}  // namespace slimeworks
