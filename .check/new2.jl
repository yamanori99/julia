using Test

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
