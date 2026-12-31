# Runs a short example many times, each time in a new process, and counts the results.
using InteractiveUtils
versioninfo(); println("commit ", Base.GIT_VERSION_INFO.commit, "\n")
example(last) = """
io = open(tempname(), "w+")
write(io, "01234567890123456789")
seekstart(io); read(io, 15); truncate(io, 5)
$last
"""
sized(n) = "n = readbytes!(io, zeros(UInt8, $n), $n); println(n)"
for (name, last) in ("10^6" => sized("10^6"), "10^7" => sized("10^7"), "10^8" => sized("10^8"), "read(io)" => "println(length(read(io)))")
    file = joinpath(mktempdir(), "example.jl"); write(file, example(last)); count = Dict{String, Int}(); shown = false
    println("== ", name); print(example(last))
    for i in 1:20
        out, err = IOBuffer(), IOBuffer()
        p = run(pipeline(ignorestatus(`$(Base.julia_cmd()) --startup-file=no $file`); stdout = out, stderr = err))
        o, e = strip(String(take!(out))), String(take!(err))
        m = match(r"EXCEPTION_\w+|signal \d+[^\n]*|ERROR: [^\n]*", e)
        what = success(p) ? "returned $o" : "exit code $(p.exitcode) signal $(p.termsignal), $(m === nothing ? "no message" : m.match)"
        count[what] = get(count, what, 0) + 1
        if !success(p) && !shown
            shown = true; println("-- output of run $i, $what\n", o, "\n", e, "-- end")
        end
    end
    println("SUMMARY $VERSION $(Sys.MACHINE) $name: ", join(("$v x $k" for (k, v) in count), "; "))
end
