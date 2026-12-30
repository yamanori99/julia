using Test

# Data that cannot be written, as on a full disk, must stay in the buffer: later
# writes must not discard it, leave a gap in its place, or report success.
@testset "failed flush keeps the data in the buffer (#44535)" begin
    mktempdir() do dir
        path = joinpath(dir, "file")
        touch(path)
        a, b, c = fill(0x01, 20_000), fill(0x02, 20_000), fill(0x03, 100)
        open(path) do readonly
            io = fdio(Base.cconvert(Cint, fd(readonly))) # the system refuses to write to this descriptor
            @test write(io, a) == length(a)
            @test_throws Base.SystemError("flush", Libc.EBADF) flush(io)
            @test write(io, b) == 0 # does not fit without a flush
            @test_throws SystemError seekstart(io)
            @test_throws SystemError truncate(io, 0)
            @test position(io) == length(a)
            @test write(io, c) == length(c)
            # let the descriptor accept data from now on
            open(file -> Libc.dup(fd(file), fd(readonly)), path, "w")
            @test write(io, b) == length(b)
            close(io)
        end
        @test read(path) == [a; c; b]
        open(path) do readonly
            io = fdio(Base.cconvert(Cint, fd(readonly)))
            write(io, "x")
            @test_throws Base.SystemError("close", Libc.EBADF) close(io)
            @test !isopen(io)
        end
    end
end
