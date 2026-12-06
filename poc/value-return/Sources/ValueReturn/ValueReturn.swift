// Feasibility proof of concept: one exported NEAR method written in Embedded Swift.
// `hello` reads the call input and returns `hello, <input>` through `value_return`.
// See docs/FEASIBILITY-embedded-swift.md.

// NEAR host functions. Every argument is a u64, in the order nearcore defines.
@_extern(wasm, module: "env", name: "input")
@_extern(c)
func input(_ registerId: UInt64)

@_extern(wasm, module: "env", name: "register_len")
@_extern(c)
func register_len(_ registerId: UInt64) -> UInt64

@_extern(wasm, module: "env", name: "read_register")
@_extern(c)
func read_register(_ registerId: UInt64, _ ptr: UInt64)

@_extern(wasm, module: "env", name: "value_return")
@_extern(c)
func value_return(_ valueLen: UInt64, _ valuePtr: UInt64)

let scratchRegister: UInt64 = 0

@_expose(wasm, "hello")
@_cdecl("hello")
func hello() {
    input(scratchRegister)
    let len = Int(register_len(scratchRegister))
    // `len` is only known at run time, so this array lives on the heap.
    // That exercises the allocator in NearRuntime.
    var name = [UInt8](repeating: 0, count: len)
    name.withUnsafeMutableBufferPointer { buf in
        read_register(scratchRegister, UInt64(UInt(bitPattern: buf.baseAddress)))
    }
    // StaticString keeps String's Unicode machinery out of the binary (see the size table).
    let prefix: StaticString = "hello, "
    let reply = Array(UnsafeBufferPointer(start: prefix.utf8Start, count: prefix.utf8CodeUnitCount)) + name
    reply.withUnsafeBufferPointer { buf in
        value_return(UInt64(buf.count), UInt64(UInt(bitPattern: buf.baseAddress)))
    }
}
