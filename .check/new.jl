# The two new test sets alone, so that they can run on an unmodified build too
using Test
text = read(joinpath(@__DIR__, "..", "test", "iostream.jl"), String)
sets = split(text[first(findfirst("# What a failed flush", text)):end], "\n# A write must"; limit = 2)
for s in (sets[1], "# A write must" * sets[2])
    try
        include_string(Main, String(s))
    catch e
        e isa LoadError || rethrow()
        println("  -> fails")
    end
end
