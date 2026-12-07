@testset "INDICATORS and extended OBJSENSE" begin
  @testset "INDICATORS section (format = $format)" for format in (:free, :fixed)
    mps_ind = """
NAME          IndExample
OBJSENSE
  MAXIMIZE
ROWS
 N  obj
 L  c1
 E  c2
 G  c3
 L  c_lin
COLUMNS
    x         obj                1.0    c1                 1.0
    x         c2                 1.0    c3                 2.0
    x         c_lin              1.0
    y         c2                 1.0
    z         c3                -1.0
RHS
    rhs       c1                10.0    c2                15.0
    rhs       c3                 4.0    c_lin             20.0
BOUNDS
 BV bnd       y
 BV bnd       z
INDICATORS
 IF c1        y                    1
 IF c2        y                    0
 IF c3        z
ENDATA
"""
    qps = with_logger(Logging.NullLogger()) do
      readqps(IOBuffer(mps_ind); mpsformat = format)
    end

    @test qps.objsense == :max
    @test qps.ncon == 4
    @test qps.nvar == 3
    @test qps.indrows == [1, 2, 3]
    @test qps.indvars == [2, 2, 3]
    @test qps.indvals == [1, 0, 1]
    @test qps.contypes == [
      QPSReader.RTYPE_LessThan,
      QPSReader.RTYPE_EqualTo,
      QPSReader.RTYPE_GreaterThan,
      QPSReader.RTYPE_LessThan,
    ]
    @test qps.ucon[1] == 10.0
    @test qps.lcon[2] == 15.0 && qps.ucon[2] == 15.0
    @test qps.lcon[3] == 4.0
  end

  @testset "80-column space-padded FixedMPS and BOUNDS after INDICATORS" begin
    ind_line_1 = rpad(" IF c1        y                    1", 80)
    ind_line_2 = rpad(" IF c2        z", 80)
    ind_line_3 = rpad(" IF c3        w                    0", 36)
    mps_padded = """
NAME          PaddedInd
ROWS
 N  obj
 L  c1
 L  c2
 L  c3
COLUMNS
    x         obj                1.0    c1                 1.0
    x         c2                 1.0    c3                 1.0
    MARK0000  'MARKER'     'INTORG'
    y         c1                 0.0
    MARK0001  'MARKER'     'INTEND'
    z         c2                 0.0
    w         c3                 0.0
RHS
    rhs       c1                10.0    c2                20.0
    rhs       c3                30.0
INDICATORS
$ind_line_1
$ind_line_2
$ind_line_3
BOUNDS
 UI bnd       z                  1.0
 BV bnd       w
 FX bnd       w                  0.0
ENDATA
"""
    qps = with_logger(Logging.NullLogger()) do
      readqps(IOBuffer(mps_padded); mpsformat = :fixed)
    end
    @test qps.indrows == [1, 2, 3]
    @test qps.indvars == [2, 3, 4]
    @test qps.indvals == [1, 1, 0]
  end

  @testset "Inline and two-line OBJSENSE variants" begin
    for (header_block, expected) in (
        ("OBJSENSE MIN", :min),
        ("OBJSENSE MAX", :max),
        ("OBJSENSE MINIMIZE", :min),
        ("OBJSENSE MAXIMIZE", :max),
        ("OBJSENSE\n  MIN", :min),
        ("OBJSENSE\n  MAX", :max),
        ("OBJSENSE\n  minimize", :min),
        ("OBJSENSE\n  MAX \$ inline comment", :max),
        ("OBJSENSE \$ header comment\n  MIN \$ body comment", :min),
        ("OBJSENSE MAX \$ inline header comment", :max),
      ),
      format in (:free, :fixed)

      mps = """
NAME          SenseTest
$header_block
ROWS
 N  obj
 L  r1
COLUMNS
    x1        obj                1.0    r1                 1.0
RHS
    rhs1      r1                 5.0
ENDATA
"""
      qps = with_logger(Logging.NullLogger()) do
        readqps(IOBuffer(mps); mpsformat = format)
      end
      @test qps.objsense == expected
    end
  end

  @testset "INDICATORS validation errors" begin
    # Objective row referenced in INDICATORS
    bad_obj = """
NAME          BadObjInd
ROWS
 N  obj
 L  c1
COLUMNS
    x         obj                1.0    c1                 1.0
    y         c1                 1.0
BOUNDS
 BV bnd       y
INDICATORS
 IF obj y 1
ENDATA
"""
    @test_throws ErrorException with_logger(Logging.NullLogger()) do
      readqps(IOBuffer(bad_obj))
    end

    # Ranged row referenced in INDICATORS
    bad_rng = """
NAME          BadRngInd
ROWS
 N  obj
 L  c1
COLUMNS
    x         obj                1.0    c1                 1.0
    y         c1                 1.0
RHS
    rhs       c1                10.0
RANGES
    rng       c1                 2.0
BOUNDS
 BV bnd       y
INDICATORS
 IF c1 y 1
ENDATA
"""
    @test_throws ErrorException with_logger(Logging.NullLogger()) do
      readqps(IOBuffer(bad_rng))
    end

    # Invalid activation value (2 instead of 0 or 1)
    bad_val = """
NAME          BadValInd
ROWS
 N  obj
 L  c1
COLUMNS
    x         obj                1.0    c1                 1.0
    y         c1                 1.0
BOUNDS
 BV bnd       y
INDICATORS
 IF c1 y 2
ENDATA
"""
    @test_throws ErrorException with_logger(Logging.NullLogger()) do
      readqps(IOBuffer(bad_val))
    end

    # Continuous variable used as indicator controller
    bad_cont = """
NAME          BadContInd
ROWS
 N  obj
 L  c1
COLUMNS
    x         obj                1.0    c1                 1.0
    y         c1                 1.0
BOUNDS
 UP bnd       y                  1.0
INDICATORS
 IF c1 y 1
ENDATA
"""
    @test_throws ErrorException with_logger(Logging.NullLogger()) do
      readqps(IOBuffer(bad_cont))
    end

    # Non-binary integer variable ([0, 2]) used as indicator controller
    bad_int = """
NAME          BadIntInd
ROWS
 N  obj
 L  c1
COLUMNS
    x         obj                1.0    c1                 1.0
    y         c1                 1.0
BOUNDS
 UI bnd       y                  2.0
INDICATORS
 IF c1 y 1
ENDATA
"""
    @test_throws ErrorException with_logger(Logging.NullLogger()) do
      readqps(IOBuffer(bad_int))
    end
  end
end
