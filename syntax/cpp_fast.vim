" clangd supplies semantic highlights. Keep lexical rules cheap on long files.
if exists('b:current_syntax')
    finish
endif
syntax keyword cppFastKeyword if else switch case default do for while break continue goto return sizeof
syntax keyword cppFastKeyword static extern const volatile register typedef inline struct enum union
syntax keyword cppFastType void char short int long float double signed unsigned bool
syntax keyword cppFastConstant true false NULL
if &l:filetype ==# 'cpp'
    syntax keyword cppFastKeyword class public private protected friend virtual override final explicit
    syntax keyword cppFastKeyword namespace using template typename this new delete operator mutable
    syntax keyword cppFastKeyword try catch throw noexcept static_assert constexpr consteval constinit
    syntax keyword cppFastKeyword concept requires co_await co_yield co_return decltype thread_local
    syntax keyword cppFastKeyword static_cast dynamic_cast const_cast reinterpret_cast alignas alignof
    syntax keyword cppFastType auto wchar_t char8_t char16_t char32_t
    syntax keyword cppFastConstant nullptr
    syntax region cppFastString start=+R"\z(\w*\)(+ end=+)\z1"+ keepend
endif
syntax match cppFastDirective "^\s*#\s*\w\+"
syntax match cppFastNumber "\<\d[0-9a-fA-FxX.']*[uUlLfF]*\>"
syntax region cppFastString start=+"+ skip=+\\.+ end=+"+ oneline
syntax region cppFastString start=+'+ skip=+\\.+ end=+'+ oneline
syntax match cppFastComment "//.*"
syntax region cppFastComment start="/\*" end="\*/" keepend
syntax sync ccomment cppFastComment minlines=15 maxlines=80
highlight default link cppFastKeyword Keyword
highlight default link cppFastType Type
highlight default link cppFastConstant Constant
highlight default link cppFastDirective PreProc
highlight default link cppFastNumber Number
highlight default link cppFastString String
highlight default link cppFastComment Comment
let b:current_syntax = 'cpp_fast'
