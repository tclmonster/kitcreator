# Go Extensions for KitCreator

This document describes KitCreator's Go integration architecture: how Go
owns the main entry point (gokit), and how Go-based Tcl extensions can be
statically linked into a Tclkit binary.

## Overview

When Go is available (`HAVE_GO=yes`), KitCreator builds the Tclkit using
`go build` instead of the traditional C linker. Go owns `main()`, and all
existing C object files (kitInit.o, Tcl libraries, extension archives) are
linked in via cgo's `CGO_LDFLAGS`.

This architecture also enables **Go-based Tcl extensions** to be statically
compiled into the same binary. Because everything shares a single Go runtime,
this avoids the multiple-GC problem that would occur with Go shared libraries.

## Go Entry Point (gokit)

The `kitsh/buildsrc/kitsh-0.0/gokit/` directory contains the Go `main`
package that replaces the traditional C `main.c`/`winMain.c` entry points.

### Source Files

| File | Purpose |
|------|---------|
| `_unix/main.go` | Unix entry: builds `argc`/`argv` from `os.Args`, calls `Tcl_Main` via cgo |
| `_win/main_gui.go` | Windows GUI entry (build tag `needwinmain`): calls `cgo_call_winmain()` |
| `_win/main_console.go` | Windows console entry (no `needwinmain` tag): same as the Unix entry |
| `_win/utf8.go` | Windows: `useUTF8Console()` sets the console code pages to UTF-8 via `golang.org/x/sys/windows`; both Windows entries call it first |
| `cgo_helpers.c` | C shims: `cgo_call_tcl_main()`, `cgo_call_tk_main()` |
| `_win/cgo_winmain.c` | `cgo_call_winmain()`, for `_win/main_gui.go`, adapted from `winMain.c` |
| `cgo_helpers.h` | Declarations for the C shims |
| `go.mod` | Module definition (`kitcreator/kitsh/gokit`), extended at configure time |

The platform directories carry a leading underscore, which the Go toolchain
always ignores — so `_unix/` and `_win/` are invisible to `go build`, `go vet`
and `go mod tidy` regardless of target. Go compiles a single directory, so
configure still assembles the package for the target first: it copies the
matching directory's files into `gokit/` (`_win/` for `mingw*`, `msys*` and
`cygwin*` hosts, `_unix/` otherwise) and leaves both directories in place,
since the underscore keeps `go mod tidy` from ever seeing either one's
imports.

Because of the flattening: a platform file's relative paths resolve from
`gokit/`, not from its location in source (`cgo_winmain.c`'s `../winMain.c` is
one); a platform file must not share a name with a top-level one
(`cgo_helpers.c`, `cgo_helpers.h`, `go.mod`), which the copy would silently
overwrite; and a file needs its own `//go:build` line if its name doesn't say
the platform, as `_win/utf8.go` does with `//go:build windows`.

### Build Mechanism

The `Makefile.tclkit.in` build recipe for the `kit` target (when `HAVE_GO=yes`):

```makefile
cd $(CURDIR)/gokit && \
CGO_ENABLED=1 \
CC="$(CC)" \
CGO_CFLAGS="$(CPPFLAGS) $(CFLAGS)" \
CGO_LDFLAGS="<all .o files, .a archives, linker flags>" \
$(GO) build -o $(CURDIR)/kit <build tags> .
```

Key points:
- `CGO_CFLAGS` and `CGO_LDFLAGS` are set as environment variables (not
  `#cgo` directives), so they apply globally to all packages in the build.
- Build tags (e.g., `needwinmain`) are passed via `GO_BUILD_TAGS`, which is
  set during configure based on the target platform.
- When `HAVE_GO=no`, the build falls back to the traditional C linker using
  `main.c`/`winMain.c`.

### Platform Selection

| Platform | Build Tags | Entry |
|----------|------------|-------|
| Unix/macOS | (none) | `_unix/main.go` -> `Tcl_Main` |
| Windows + Tk | `needwinmain` | `_win/main_gui.go` -> `cgo_call_winmain` -> `Tk_Main` |
| Windows, no Tk | (none) | `_win/main_console.go` -> `Tcl_Main` |

## Go Extension Architecture

### How C Extensions Work (existing)

For reference, the existing C extension pipeline:

1. Each extension builds `.a` archive files into `<ext>/inst/lib/`
2. `DC_FIND_TCLKIT_LIBS` (in `aclocal.m4`) discovers them at configure time
3. It generates `kitInit-libs.h`, which defines `_Tclkit_GenericLib_Init()`
4. `kitInit.c` calls that function during `TclKit_AppInit`, which registers
   each extension via `Tcl_StaticPackage()`

### How Go Extensions Work

Go extensions follow an analogous pattern:

1. Each extension places a Go package in `<ext>/inst/go-pkg/`
2. `DC_FIND_GOKIT_LIBS` (in `aclocal.m4`) discovers them at configure time
3. It generates `gokit/kitInit-libs.go` with blank imports for each package
4. It appends `require`/`replace` blocks to `gokit/go.mod` so Go can resolve
   the local packages
5. If an extension exports an `<Ext>_Init` function (via `//export`), the
   build system emits an `extern` declaration and `Tcl_StaticPackage()` call
   into `kitInit-libs.h` — the same file used for C extension registration

This ensures Go extensions are registered at the same point in the lifecycle
as C extensions — during `TclKit_AppInit`, after Tcl is initialized.

### Go Extension Package Layout

An extension named `myext` would provide:

```
myext/inst/go-pkg/
    go.mod         # module kitcreator/ext/myext
    myext.go       # Extension implementation (cgo), exports Myext_Init
```

**Module path convention:** `kitcreator/ext/<dirname>`

**Registration convention:** The extension exports `<Ext>_Init` (first letter
capitalized) as a Go function using `//export <Ext>_Init`. The build system
detects this and emits `Tcl_StaticPackage()` registration into `kitInit-libs.h`
alongside C extensions. No manual registration files are needed.

An extension whose commands are safe for safe interpreters also exports
`<Ext>_SafeInit` (`//export <Ext>_SafeInit`); it is passed to
`Tcl_StaticPackage()` as the safe init function, so `load {} <Ext> $child`
works in a safe interp. Without it, Tcl refuses such a load, as for C
extensions without one. `gotest` shows the pattern.

**Key rules:**
- No `#cgo CFLAGS:` or `#cgo LDFLAGS:` directives are needed. The Makefile
  sets `CGO_CFLAGS` and `CGO_LDFLAGS` as environment variables, which apply
  globally to all packages built by `go build`.

### Extension Types

An extension can be:

| Type | C archive (`inst/lib/*.a`) | Go package (`inst/go-pkg/`) | Notes |
|------|---|----|-------|
| **C-only** | Yes | No | Traditional path via `kitInit-libs.h` |
| **Go-only** | No | Yes | Registered via `kitInit-libs.h` (same as C extensions) |
| **Hybrid** | Yes | Yes | Should register via one path only to avoid duplicates |

### Auto-Discovery (`DC_FIND_GOKIT_LIBS`)

The `DC_FIND_GOKIT_LIBS` macro in `aclocal.m4`:

1. Guards on `HAVE_GO=yes` (silently skipped otherwise)
2. Assembles `gokit/` from the platform directory for the target (see Source
   Files)
3. Scans `../../../*/inst/go-pkg/` for directories containing `.go` files
4. For each discovered extension, accumulates:
   - A blank import line for `kitInit-libs.go`
   - A `require` entry for `go.mod`
   - A `replace` entry pointing to the local source path
   - If a `//export <Ext>_Init` line is found in the `.go` files, an `extern`
     declaration is written to `kitInit-libs.h` and `DC_ADD_STATIC_PACKAGE`
     adds its `Tcl_StaticPackage()` call, with `<Ext>_SafeInit` if a
     `//export <Ext>_SafeInit` line is found
5. Generates `gokit/kitInit-libs.go`
6. Appends `require`/`replace` blocks to `gokit/go.mod` when extensions were
   found
7. Runs `go mod tidy` in `gokit/`, resolving the extensions' dependencies and
   the platform sources' own imports

This macro is called within `DC_FIND_TCLKIT_LIBS`, before the
`_Tclkit_GenericLib_Init` function is written to `kitInit-libs.h`, so that
Go extension init functions are included alongside C extensions.

### Generated Files

**`gokit/kitInit-libs.go`** (with extensions):
```go
// Code generated by configure. DO NOT EDIT.

package main

import (
	_ "kitcreator/ext/myext"
	_ "kitcreator/ext/anotherext"
)
```

**`gokit/kitInit-libs.go`** (no extensions found):
```go
// Code generated by configure. DO NOT EDIT.

package main
```

**`gokit/go.mod`** (appended to the build copy):
```
module kitcreator/kitsh/gokit

go 1.21

require (
	kitcreator/ext/myext v0.0.0
	kitcreator/ext/anotherext v0.0.0
)

replace (
	kitcreator/ext/myext => ../../../../myext/inst/go-pkg
	kitcreator/ext/anotherext => ../../../../anotherext/inst/go-pkg
)
```

The `replace` paths are relative from the `gokit/` build directory up through
the build tree to the extension's source: `gokit/` -> `kitsh-0.0/` ->
`build/` -> `kitsh/` -> kitcreator root -> `<ext>/inst/go-pkg`.

## Writing a Go Extension

Here is a minimal example for an extension called `hello`:

**`hello/inst/go-pkg/go.mod`:**
```
module kitcreator/ext/hello

go 1.21
```

**`hello/inst/go-pkg/hello.go`:**
```go
package hello

/*
#include "tclcgo.h"
#include <stdlib.h>

// Extern must match the cgo-generated types (using the typedef).
extern int HelloCmd(ClientData, Tcl_Interp *, int, Tcl_ObjArgs);
*/
import "C"
import "unsafe"

//export Hello_Init
func Hello_Init(interp *C.Tcl_Interp) C.int {
	// Cast required: cgo does nominal type checking on function pointers,
	// so the //export function must be explicitly cast to *C.Tcl_ObjCmdProc.
	C.cgo_Tcl_CreateObjCommand(interp, C.CString("hello"),
		(*C.Tcl_ObjCmdProc)(C.HelloCmd), nil, nil)
	return C.cgo_Tcl_PkgProvide(interp, C.CString("hello"), C.CString("1.0"))
}

//export HelloCmd
func HelloCmd(clientData C.ClientData, interp *C.Tcl_Interp, objc C.int, objv C.Tcl_ObjArgs) C.int {
	C.Tcl_SetObjResult(interp, C.Tcl_NewStringObj(C.CString("Hello from Go!"), C.Tcl_Size(-1)))
	return C.TCL_OK
}
```

The build system auto-detects the `//export Hello_Init` function and emits
a `Tcl_StaticPackage()` registration call in `kitInit-libs.h`. No manual
registration files are needed.

### Cgo Patterns for Tcl Callbacks

Go's cgo has several constraints that affect how Go code interacts with
Tcl's C API:

1. **`const` pointer types:** Go cannot express `const` in pointer types.
   `Tcl_ObjCmdProc` requires `Tcl_Obj *const *objv`, but `**C.Tcl_Obj` maps
   to `Tcl_Obj **`. The solution is a C typedef
   (`typedef Tcl_Obj *const *Tcl_ObjArgs`, provided by `tclcgo.h`). Using
   `C.Tcl_ObjArgs` in the Go function signature makes cgo generate the
   correct const-qualified type.

2. **Nominal function pointer checking:** cgo won't implicitly accept a
   function pointer as `Tcl_ObjCmdProc *`, even if the signatures match.
   An explicit cast is required: `(*C.Tcl_ObjCmdProc)(C.MyFunc)`.

3. **Extern declarations for `//export` functions:** To reference an
   `//export`ed function as `C.MyFunc` from Go code, you must provide a
   matching `extern` declaration in the cgo preamble. The extern's parameter
   types must exactly match what cgo generates (use the same typedef).

4. **Macros:** cgo cannot call C macros, and many Tcl API entry points are
   macros in some Tcl version or build configuration (`Tcl_PkgProvide`
   always, `Tcl_GetString` in 9.x, `Tcl_MutexLock` without threads).
   Calling one fails with `could not determine what C.Tcl_... refers to`;
   call its `C.cgo_Tcl_<Name>` wrapper instead (see below).

5. **`objc` must match the registration:** `Tcl_ObjCmdProc` takes
   `int objc`, `Tcl_ObjCmdProc2` takes `Tcl_Size objc`. A command declared
   with `objc C.Tcl_Size` but registered with `cgo_Tcl_CreateObjCommand`
   reads 64 bits where Tcl passed 32, and works only while the upper half
   happens to be zero; the cast from item 2 hides the mismatch. Declare
   `objc C.int`, as the bundled extensions do, or, in a Tcl 9-only
   extension, register with `cgo_Tcl_CreateObjCommand2` and
   `(*C.Tcl_ObjCmdProc2)`.

### Shared cgo Header (`tclcgo.h`)

`kitsh/buildsrc/kitsh-0.0/tclcgo.h` holds the cgo glue shared by all Go
extensions. The kitsh build directory is always the first `-I` in
`CGO_CFLAGS`, so an extension only needs `#include "tclcgo.h"`. It provides:

- The `Tcl_Size` compatibility typedef for Tcl 8.6
- The `Tcl_ObjArgs` typedef
- `cgo_Tcl_<Name>` wrappers for every Tcl function that is a macro in any
  supported Tcl version or build configuration

Go code may call a wrapper (`C.cgo_Tcl_GetString(obj)`) or the function the
macro expands to (`C.Tcl_GetStringFromObj(obj, nil)`); the bundled
extensions use the wrappers.

To add a missing wrapper, write a `static inline` function named
`cgo_<Tcl function>` with the documented parameters whose body just calls
the Tcl function; the C preprocessor resolves the macro. If the function is
missing from some Tcl version, guard the wrapper on `TCL_MAJOR_VERSION`
(`cgo_Tcl_CreateObjCommand2`) or give that version an equivalent body
(`cgo_Tcl_BounceRefCount`). Being `static inline`, each Go package compiles
its own copy, so nothing collides at link time.

After building, the extension is available in Tcl:
```tcl
package require hello
hello   ;# => "Hello from Go!"
```

## Build Behavior

| Scenario | Result |
|----------|--------|
| No Go extensions present | `kitInit-libs.go` generated with just `package main`; `go.mod` gains only what the platform sources import (nothing on Unix) |
| Go extensions present | Blank imports and `go.mod` entries generated; extensions linked into binary |
| `HAVE_GO=no` (or Go unavailable) | `DC_FIND_GOKIT_LIBS` is skipped entirely; C fallback build used |
