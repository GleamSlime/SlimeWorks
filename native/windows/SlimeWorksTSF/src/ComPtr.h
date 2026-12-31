// 极简 COM 智能指针（避免依赖 ATL / WRL）
#pragma once

#include <cstddef>
#include <utility>

namespace slimeworks {

template <typename T>
class ComPtr {
public:
    ComPtr() = default;
    ComPtr(std::nullptr_t) {}
    /// addRef=false 时接管调用方已持有的引用（弱引用请用 addRef=true）。
    explicit ComPtr(T* ptr, bool addRef = false) : m_ptr(ptr) {
        if (m_ptr != nullptr && addRef) {
            m_ptr->AddRef();
        }
    }
    ComPtr(const ComPtr& other) : m_ptr(other.m_ptr) {
        if (m_ptr != nullptr) {
            m_ptr->AddRef();
        }
    }
    ComPtr(ComPtr&& other) noexcept : m_ptr(other.m_ptr) { other.m_ptr = nullptr; }
    ~ComPtr() { Reset(); }

    ComPtr& operator=(const ComPtr& other) {
        if (this != &other) {
            Reset();
            m_ptr = other.m_ptr;
            if (m_ptr != nullptr) {
                m_ptr->AddRef();
            }
        }
        return *this;
    }
    ComPtr& operator=(ComPtr&& other) noexcept {
        if (this != &other) {
            Reset();
            m_ptr = other.m_ptr;
            other.m_ptr = nullptr;
        }
        return *this;
    }
    ComPtr& operator=(std::nullptr_t) {
        Reset();
        return *this;
    }

    T* Get() const { return m_ptr; }
    /// 用于把新接口指针写入：先释放原有引用，再返回地址（QueryInterface 的标准用法）。
    T** Put() {
        Reset();
        return &m_ptr;
    }
    /// 用于把接口指针交给 reinterpret_cast 的 void** 输出参数。
    void** PutVoid() { return reinterpret_cast<void**>(Put()); }

    T* operator->() const { return m_ptr; }
    explicit operator bool() const { return m_ptr != nullptr; }

    void Reset() {
        if (m_ptr != nullptr) {
            m_ptr->Release();
            m_ptr = nullptr;
        }
    }
    /// 放弃所有权并返回裸指针（不释放引用）。
    T* Detach() {
        T* p = m_ptr;
        m_ptr = nullptr;
        return p;
    }
    /// 接管裸指针（先释放原有引用）。
    void Attach(T* p) {
        Reset();
        m_ptr = p;
    }

private:
    T* m_ptr = nullptr;
};

}  // namespace slimeworks
