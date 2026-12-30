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

# A write that fails must throw, whether the data goes to the file directly or has to
# wait for buffered data that cannot be flushed.
@testset "failed writes throw (#44535)" begin
    mktemp() do path, _
        open(path) do readonly
            err = Base.SystemError("write", Libc.EBADF)
            io = fdio(Base.cconvert(Cint, fd(readonly))) # the system refuses to write to this descriptor
            @test_throws err write(io, zeros(UInt8, 10^6))
            @test write(io, zeros(UInt8, 20_000)) == 20_000
            @test_throws err write(io, zeros(UInt8, 20_000))
            @test_throws err for _ in 1:20_000
                write(io, 0x00)
            end
            @test_throws SystemError close(io)
        end
    end
    if ispath("/dev/full")
        @test_throws Base.SystemError("write", Libc.ENOSPC) write("/dev/full", zeros(UInt8, 10^6))
    end
end
