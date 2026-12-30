# julia compare.jl A1 A2 B1 B2: outputs of `EACH=1 julia fuzz.jl plain ...`, two runs of each of two builds.
# A seed whose checksum differs between two runs of the same build read memory that was never
# written (the file was cut shorter under the position); such seeds are left out.
rd(f) = Dict(parse(Int, a) => b for (a, b) in (split(l) for l in eachline(f) if occursin(r"^\d+ \d+$", l)))
a1, a2, b1, b2 = rd.(ARGS)
stable = [s for s in keys(a1) if a1[s] == a2[s] && b1[s] == b2[s]]
differ = sort([s for s in stable if a1[s] != b1[s]])
println(length(a1), " seeds, ", length(a1) - length(stable), " left out, ", length(differ), " differ between the builds", isempty(differ) ? "" : ": $(differ[1:min(end, 10)])")
exit(isempty(differ) ? 0 : 1)
