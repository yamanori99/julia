# julia disk.jl DIR      DIR is a small empty volume of about 10 MB
# Tries writes when the disk is full for a while. Makes and removes only files in DIR.
d = ARGS[1]; filler = joinpath(d, "filler"); out = joinpath(d, "out")
att(f) = try f() catch e; sprint(showerror, e) end
function fill_disk()
    open(filler, "w") do io end
    # small synchronous pieces until nothing fits
    io = Base.Filesystem.open(filler, Base.Filesystem.JL_O_WRONLY | Base.Filesystem.JL_O_APPEND, 0o600)
    for n in (2^20, 2^16, 4096, 512), _ in 1:10^5
        try write(io, zeros(UInt8, n)) catch; break end
        stat(filler).size > 10^9 && error("this disk is too large")
    end
    close(io)
end
println(VERSION, " ", Sys.MACHINE, " free ", diskstat(d).available)
for first in (20_000, 32_000)
    fill_disk()
    io = open(out, "w")
    a, b, c = fill(0x01, first), fill(0x02, 20_000), fill(0x03, 100)
    r = Any[att(() -> write(io, x)) for x in (a, b)]
    push!(r, att(() -> flush(io)))
    rm(filler)
    push!(r, att(() -> write(io, c)), att(() -> close(io)))
    data = read(out)
    println("small writes, first ", first, "\n  results ", r)
    println("  size ", length(data), " zeros ", count(iszero, data), " a and c intact ", data == [a; c])
    rm(out)
end
fill_disk()
println("one large write: ", att(() -> write(out, ones(UInt8, 20_000_000))))
println("  size ", filesize(out))
rm(out; force = true); rm(filler; force = true)
