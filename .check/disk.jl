# julia disk.jl DIR      DIR is a small empty volume of 10 to 20 MB
# Tries writes when the disk is full for a while. Makes and removes only files in DIR.
d = ARGS[1]; filler = joinpath(d, "filler"); out = joinpath(d, "out")
att(f) = try f() catch e; sprint(showerror, e) end
function try_write(io, n)
    try
        write(io, zeros(UInt8, n))
        return true
    catch
        return false
    end
end
function fill_disk()
    fs = Base.Filesystem
    io = fs.open(filler, fs.JL_O_WRONLY | fs.JL_O_APPEND | fs.JL_O_CREAT, 0o600)
    for round in 1:3 # some file systems give space back a little later
        for n in (2^20, 2^16, 4096, 512)
            while try_write(io, n)
                filesize(filler) > 10^8 && error("this disk is too large")
            end
        end
        sleep(1)
    end
    close(io)
end
println(VERSION, " ", Sys.MACHINE, " free ", diskstat(d).available)
for first in (20_000, 32_000)
    io = open(out, "w") # a full disk may refuse a new file
    fill_disk()
    a, b, c = fill(0x01, first), fill(0x02, 20_000), fill(0x03, 100)
    r = Any[att(() -> write(io, x)) for x in (a, b)]
    push!(r, att(() -> flush(io)))
    left = diskstat(d).available
    rm(filler); sleep(2)
    push!(r, att(() -> write(io, c)), att(() -> close(io)))
    data = read(out)
    println("small writes, first ", first, ", space left when full ", left, "\n  results ", r)
    println("  size ", length(data), " zeros ", count(iszero, data), " a and c intact ", data == [a; c])
    rm(out)
end
io = open(out, "w"); fill_disk()
println("one large write: ", att(() -> write(io, ones(UInt8, 20_000_000))), ", close: ", att(() -> close(io)))
println("  size ", filesize(out))
rm(out; force = true); rm(filler; force = true)
