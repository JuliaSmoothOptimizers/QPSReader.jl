struct _TestSeekableIO{S <: IO} <: IO
  io::S
end
Base.eof(w::_TestSeekableIO) = eof(w.io)
Base.read(w::_TestSeekableIO, ::Type{UInt8}) = read(w.io, UInt8)
Base.seekstart(w::_TestSeekableIO) = (seekstart(w.io); w)

@testset "Generic scalar types and exact Rationals" begin
  @testset "Exact ASCII decimal rational parser" begin
    parse_rat = QPSReader._parse_val

    # Helper: BigInt is a mutable struct, so check exact type + exact numerator/denominator
    is_exact_bigrat(x, num, den) =
      (x isa Rational{BigInt}) && (numerator(x) == BigInt(num)) && (denominator(x) == BigInt(den))

    # Non-dyadic decimals (no Float64 IEEE-754 contamination)
    @test is_exact_bigrat(parse_rat(Rational{BigInt}, "0.1"), 1, 10)
    @test is_exact_bigrat(parse_rat(Rational{BigInt}, "-0.3"), -3, 10)
    @test parse_rat(Rational{Int64}, "+0.7") === 7 // 10

    # Leading/trailing decimal points and zeros
    @test is_exact_bigrat(parse_rat(Rational{BigInt}, ".125"), 1, 8)
    @test is_exact_bigrat(parse_rat(Rational{BigInt}, "-.25"), -1, 4)
    @test is_exact_bigrat(parse_rat(Rational{BigInt}, "20."), 20, 1)
    @test is_exact_bigrat(parse_rat(Rational{BigInt}, "-0.000e-12"), 0, 1)
    @test parse_rat(Rational{Int64}, "0") === 0 // 1

    # Scientific and Fortran D/d exponents
    @test is_exact_bigrat(parse_rat(Rational{BigInt}, "1.25e-4"), 1, 8000)
    @test is_exact_bigrat(parse_rat(Rational{BigInt}, "-2.48E+16"), -24800000000000000, 1)
    @test is_exact_bigrat(parse_rat(Rational{BigInt}, "1.5D-02"), 3, 200)
    @test parse_rat(Rational{Int64}, "-3.0d+02") === -300 // 1
    @test parse_rat(BigFloat, "1.5D-02") == parse(BigFloat, "1.5e-02")

    # Rational literal passthrough & gcd reduction before narrowing to Int64
    @test parse_rat(Rational{Int64}, "3//7") === 3 // 7
    @test parse_rat(Rational{Int64}, "0.5000000000000000000000") === 1 // 2

    # Malformed inputs
    @test_throws ArgumentError parse_rat(Rational{BigInt}, "")
    @test_throws ArgumentError parse_rat(Rational{BigInt}, "   ")
    @test_throws ArgumentError parse_rat(Rational{BigInt}, "+")
    @test_throws ArgumentError parse_rat(Rational{BigInt}, ".")
    @test_throws ArgumentError parse_rat(Rational{BigInt}, "1.2.3")
    @test_throws ArgumentError parse_rat(Rational{BigInt}, "1.0e")
    @test_throws ArgumentError parse_rat(Rational{BigInt}, "abc")
  end

  @testset "Default constructors and UnionAll compatibility" begin
    q_default = QPSData()
    @test q_default isa QPSData{Float64}
    @test q_default isa QPSData

    q_rat = QPSData{Rational{BigInt}}()
    @test q_rat isa QPSData{Rational{BigInt}}
    @test q_rat isa QPSData
    @test q_rat.c0 isa Rational{BigInt} && q_rat.c0 == 0 // 1

    # Types without genuine infinity (e.g. Int8, Int64, BigInt) must throw ArgumentError
    @test_throws ArgumentError QPSReader._pos_inf(Int8)
    @test_throws ArgumentError QPSReader._pos_inf(Int64)
    @test_throws ArgumentError QPSReader._pos_inf(BigInt)
    @test_throws ArgumentError with_logger(Logging.NullLogger()) do
      readqps(Int8, "dat/qp-example.qps")
    end
  end

  @testset "QP example across T in (Float32, BigFloat, Rational{Int64}, Rational{BigInt})" begin
    for T in (Float32, BigFloat, Rational{Int64}, Rational{BigInt}), format in (:fixed, :free)
      qp = with_logger(Logging.NullLogger()) do
        readqps(T, "dat/qp-example.qps"; mpsformat = format)
      end

      @test qp isa QPSData{T}
      @test qp isa QPSData
      @test qp.c0 == T(4)
      @test qp.c == T[3 // 2, -2]
      Q = sparse(qp.qrows, qp.qcols, qp.qvals, qp.nvar, qp.nvar)
      A = sparse(qp.arows, qp.acols, qp.avals, qp.ncon, qp.nvar)
      @test Matrix(Q) == T[8 0; 2 10]
      @test Matrix(A) == T[2 1; -1 2]

      pinf = QPSReader._pos_inf(T)
      ninf = QPSReader._neg_inf(T)
      @test isinf(pinf) && pinf > zero(T)
      @test isinf(ninf) && ninf < zero(T)
      @test qp.lcon == T[2, ninf]
      @test qp.ucon == T[pinf, 6]
      @test qp.lvar == T[0, 0]
      @test qp.uvar == T[20, pinf]
    end
  end

  @testset "MILP bounds and exact non-dyadic decimals in Rational{BigInt}" begin
    for T in (Rational{Int128}, Rational{BigInt}), format in (:fixed, :free)
      milp = with_logger(Logging.NullLogger()) do
        readqps(T, "dat/milp.mps"; mpsformat = format)
      end
      pinf = QPSReader._pos_inf(T)
      ninf = QPSReader._neg_inf(T)

      @test (milp.lvar[1], milp.uvar[1]) == (T(0), pinf)
      @test (milp.lvar[2], milp.uvar[2]) == (T(0), T(1))
      @test (milp.lvar[3], milp.uvar[3]) == (T(0), T(1))
      @test (milp.lvar[4], milp.uvar[4]) == (T(-4), pinf)
      @test (milp.lvar[5], milp.uvar[5]) == (T(0), T(5))
      @test (milp.lvar[6], milp.uvar[6]) == (ninf, T(-6))
      @test (milp.lvar[7], milp.uvar[7]) == (T(-7), T(7))
      @test (milp.lvar[17], milp.uvar[17]) == (ninf, T(-17))
    end

    # rim_rng.qps contains non-dyadic decimals 4.1, 1.5, -2.1, 3.1, 3.9
    rng_rat = with_logger(Logging.NullLogger()) do
      readqps(Rational{BigInt}, "dat/rim_rng.qps")
    end
    @test rng_rat.c0 == BigInt(41) // BigInt(10)
    @test rng_rat.lcon == Rational{BigInt}[2, 39 // 10]
    @test rng_rat.ucon == Rational{BigInt}[31 // 10, 6]

    # Netlib AFIRO.SIF in exact Rational{BigInt}
    afiro_path = joinpath(fetch_netlib(), "AFIRO.SIF")
    afiro_rat = with_logger(Logging.NullLogger()) do
      readqps(Rational{BigInt}, afiro_path; mpsformat = :fixed)
    end
    @test afiro_rat isa QPSData{Rational{BigInt}}
    @test afiro_rat.nvar == 32
    @test afiro_rat.ncon == 27
  end

  @testset "Non-seekable IO stream (e.g. gzip decompression stream)" begin
    # Base.BufferStream throws MethodError on seekstart; verify direct streaming works
    mps_text = read("dat/qp-example.qps", String)
    stream = Base.BufferStream()
    write(stream, mps_text)
    close(stream)
    qp_stream = with_logger(Logging.NullLogger()) do
      readqps(Rational{BigInt}, stream)
    end
    @test qp_stream.nvar == 2
    @test qp_stream.ncon == 2
    @test qp_stream.c == Rational{BigInt}[3 // 2, -2]

    # Custom seekable IO wrapper (neither IOStream nor IOBuffer) must still rewind on reread
    wrapped = _TestSeekableIO(IOBuffer(mps_text))
    qp_first = with_logger(Logging.NullLogger()) do
      readqps(Rational{BigInt}, wrapped)
    end
    qp_reread = with_logger(Logging.NullLogger()) do
      readqps(Rational{BigInt}, wrapped)
    end
    @test qp_first.nvar == 2 && qp_reread.nvar == 2
    @test qp_reread.c == Rational{BigInt}[3 // 2, -2]
  end
end
