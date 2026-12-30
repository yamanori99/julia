# julia fuzz.jl MODE FIRST LAST [DIR]
# Calls write, read, skip, seek, truncate, flush, eof and so on in a random order on an IOStream.
#   plain  no failures. Prints a checksum of every result and of the file, to compare two builds.
#   ebadf  the descriptor refuses writes for a while (as in test/iostream.jl).
#   disk   DIR is a small empty volume (1 to 20 MB) that is filled and freed again.
# In ebadf and disk every write that returned must be in the file at its position at the end.
# With LOSS_OK set, lost data counts only if no write, flush, or close threw a SystemError.
# truncate first seeks to the new end if the position is beyond it: otherwise a later read copies from
# outside the buffer, also without these changes, and may crash. TRUNC_BELOW=1 leaves out that seek.
# The last line of fuzz.log names the seed and the call that was running, should it hang.
using Random
const MODE = ARGS[1]; const DIR = MODE == "disk" ? ARGS[4] : mktempdir()
const FS = Base.Filesystem
const LOSS_OK = haskey(ENV, "LOSS_OK")
const TRUNC_BELOW = haskey(ENV, "TRUNC_BELOW")
const LEFT_LOCKED = Dict{String, Any}()
lseek(f, off, wh) = @static Sys.iswindows() ? ccall(:_lseeki64, Int64, (Cint, Int64, Cint), f, off, wh) :
    ccall(:lseek, Int64, (Cint, Int64, Cint), f, off, wh)
function switch!(target, to)          # point `target` at the file of `to`, at the same offset
    p = lseek(target, 0, 1); Libc.dup(RawFD(to), RawFD(target)); lseek(target, p, 0)
end
function fill_disk(leave)             # fill the volume, then free `leave` blocks
    f = joinpath(DIR, "filler"); io = FS.open(f, FS.JL_O_WRONLY | FS.JL_O_APPEND | FS.JL_O_CREAT, 0o600)
    for n in (2^20, 2^16, 4096, 512); while (try write(io, zeros(UInt8, n)); true catch; false end) end; end
    close(io); io = FS.open(f, FS.JL_O_WRONLY)   # on Windows a file opened to append cannot be cut
    truncate(io, max(0, filesize(f) - 4096 * leave)); close(io)
end
free_disk() = rm(joinpath(DIR, "filler"); force = true)
function cut(io, to)                  # on Windows a cut that fails to make the file longer moves the descriptor,
    p = position(io)                  # also without these changes; so go back, unless TRUNC_BELOW is set
    try truncate(io, to) catch; TRUNC_BELOW || try seek(io, p) catch end; rethrow() end
end
function run(seed, log)
    rng = Xoshiro(seed); path = joinpath(DIR, "out"); rm(path; force = true)
    mode = rand(rng, ("w+", "w", "a")); local w, r, r2, fdn
    if MODE == "ebadf"
        touch(path); w = open(path, "r+"); r = open(path); r2 = open(path)
        fdn = Base.cconvert(Cint, fd(r)); io = fdio(fdn)
    else
        free_disk(); io = open(path, mode)
    end
    model = UInt8[]; ops = String[mode]; crc = UInt32(0); ok = true; threw = false
    note(x) = (crc = Base._crc32c(codeunits(repr(x)), crc))
    grow!(n) = (o = length(model); resize!(model, n); model[o+1:end] .= 0)   # 0 stands for "unknown"
    put!(pos, d) = (length(model) < pos + length(d) && grow!(pos + length(d)); model[pos+1:pos+length(d)] = d)
    for step in 1:rand(rng, 5:40)
        k = rand(rng, 1:17)
        if k <= 2
            MODE == "plain" && continue
            if k == 1
                MODE == "ebadf" ? switch!(fdn, Base.cconvert(Cint, fd(w))) : free_disk(); push!(ops, "WORKS")
            else
                l = rand(rng, 0:3); MODE == "ebadf" ? switch!(fdn, Base.cconvert(Cint, fd(r2))) : fill_disk(l); push!(ops, "FAILS$l")
            end
            continue
        end
        n = rand(rng, (1, 8, 100, 5000, 20000, 40000, 100000)); d = rand(rng, 0x01:0xff, n); back = rand(rng, 1:200)
        to = rand(rng, 0:max(1, length(model)))
        name, f = k <= 6 ? ("write $n", () -> begin
                p = position(io)
                # a write that throws may have put a part of its data into the file
                m = try write(io, d) catch; put!(p, zeros(UInt8, n)); rethrow() end
                (m == n && position(io) == p + n) || error("count")
                mode == "a" || put!(p, d); m
            end) :
            k == 7 ? ("byte", () -> (p = position(io); m = write(io, d[1]); mode == "a" || put!(p, d[1:1]); m)) :
            k == 8 ? ("flush", () -> flush(io)) :
            k == 9 ? ("skip -$back", () -> (skip(io, -back); nothing)) :
            k == 10 ? ("skip $back", () -> (skip(io, back); nothing)) :
            k == 11 ? ("read Int64", () -> read(io, Int64)) :
            k == 12 ? ("read $n", () -> read(io, n)) :
            k == 13 ? ("eof/peek/readline", () -> (eof(io), peek(io), readline(io))) :
            k == 14 ? ("seek $to", () -> (seek(io, to); nothing)) :
            k == 15 ? ("readavailable/read", () -> (readavailable(io), read(io))) :
            k == 16 ? ("seekend/readbytes", () -> (seekend(io); b = zeros(UInt8, 10); (readbytes!(io, b), b))) :
                      ("truncate $to", () -> (TRUNC_BELOW || position(io) <= to || seek(io, to); cut(io, to); mode == "a" || (to < length(model) ? resize!(model, to) : grow!(to)); nothing))
        push!(ops, name); println(log, seed, " ", name); flush(log)
        res = try f() catch e
            e isa Union{SystemError, EOFError, ArgumentError} || (ok = false; push!(ops, "!! $e"))
            threw |= e isa SystemError; ops[end] *= " x"; typeof(e)
        end
        note((name, res, try position(io) catch e; typeof(e) end)); haskey(ENV, "OPS") && println(seed, " ", name, " ", crc, " ", res isa Tuple ? map(x -> x isa AbstractVector ? (length(x), Base._crc32c(x)) : x, res) : res isa AbstractVector ? (length(res), Base._crc32c(res)) : res)
        if islocked(io.lock)   # some call left the stream locked; say which, and go on
            push!(get!(LEFT_LOCKED, first(split(name)), Any[]), res); while islocked(io.lock); unlock(io.lock); end
        end
    end
    MODE == "ebadf" ? switch!(fdn, Base.cconvert(Cint, fd(w))) : free_disk()
    try close(io) catch e; threw = true; LOSS_OK || (ok = false); push!(ops, "close: $e") end
    data = read(path); note(data)
    bad = findfirst(i -> model[i] != 0 && (i > length(data) || model[i] != data[i]), eachindex(model))
    LOSS_OK && threw && (bad = nothing)   # data may be lost, but never without an exception
    (ok && bad === nothing) || println("seed $seed bad: file ", length(data), " model ", length(model), " first difference ", bad, "\n  ", join(ops, ", "))
    MODE == "ebadf" && (close(w); close(r2); close(r))
    rm(path)
    return ok && bad === nothing, crc
end
a, b = parse.(Int, ARGS[2:3])
nbad = 0; total = UInt32(0)
open("fuzz.log", "w") do log
    for s in a:b
        good, c = run(s, log); global nbad += !good; global total = Base._crc32c(codeunits(string(c)), total)
        haskey(ENV, "EACH") && println(s, " ", c)
    end
end
println("$MODE seeds $a:$b, bad: $nbad", MODE == "plain" ? ", checksum $(string(total, base = 16))" : "")
isempty(LEFT_LOCKED) || println("left the stream locked: ", Dict(k => unique(v) for (k, v) in LEFT_LOCKED))
exit(nbad == 0 ? 0 : 1)
