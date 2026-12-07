# http://lpsolve.sourceforge.net/5.5/mps-format.htm
# https://doi.org/10.1080/10556789908805768

"""
    RowType

An Enum of possible row types.

* `RTYPE_Objective`: objective row (`'N'`)
* `RTYPE_EqualTo`: equality constraint (`'E'`)
* `RTYPE_LessThan`: less-than constraint (`'L'`)
* `RTYPE_GreaterThan`: greter-than constraint (`'G'`)
"""
@enum RowType begin
  RTYPE_Objective
  RTYPE_EqualTo
  RTYPE_LessThan
  RTYPE_GreaterThan
end

function row_type(rtype::String)
  if rtype == "E"
    return RTYPE_EqualTo
  elseif rtype == "L"
    return RTYPE_LessThan
  elseif rtype == "G"
    return RTYPE_GreaterThan
  elseif rtype == "N"
    return RTYPE_Objective
  else
    error("Unknown row type $rtype")
  end
end

"""
    VariableType

An Enum of possible variable types.

* `VTYPE_Marked`: marked integer (for internal use)
* `VTYPE_Continuous`: continuous variable
* `VTYPE_Binary`: binary variable
* `VTYPE_Integer`: integer variable
* `VTYPE_SemiContinuous`: semi-continuous variable
* `VTYPE_SemiInteger`: semi-integer variable
"""
@enum VariableType begin
  VTYPE_Marked
  VTYPE_Continuous
  VTYPE_Binary
  VTYPE_Integer
  VTYPE_SemiContinuous
  VTYPE_SemiInteger
end

mutable struct QPSData{T <: Real}
  nvar::Int                        # number of variables
  ncon::Int                        # number of constraints
  objsense::Symbol                 # :min, :max or :notset
  c0::T                            # constant term in objective
  c::Vector{T}                     # linear term in objective

  # Quadratic objective, in COO format
  qrows::Vector{Int}
  qcols::Vector{Int}
  qvals::Vector{T}

  # Constraint matrix, in COO format
  arows::Vector{Int}
  acols::Vector{Int}
  avals::Vector{T}

  lcon::Vector{T}                  # constraints lower bounds
  ucon::Vector{T}                  # constraints upper bounds
  lvar::Vector{T}                  # variables lower bounds
  uvar::Vector{T}                  # variables upper bounds

  name::Union{Nothing, String}     # problem name
  objname::Union{Nothing, String}  # objective function name
  rhsname::Union{Nothing, String}  # Name of RHS field
  bndname::Union{Nothing, String}  # Name of BOUNDS field
  rngname::Union{Nothing, String}  # Name of RANGES field
  varnames::Vector{String}         # variable names, aka column names
  connames::Vector{String}         # constraint names, aka row names

  # name => index mapping for variables
  # Variables are indexed from 1 and onwards
  varindices::Dict{String, Int}
  # name => index mapping for constraints
  # Constraints are indexed from 1 and onwards
  # Recorded objective function has index 0
  # Rim objective rows have index -1
  conindices::Dict{String, Int}

  # Variable types
  vartypes::Vector{VariableType}
  # Constraint types (senses)
  contypes::Vector{RowType}

  # Constructor
  QPSData{T}() where {T <: Real} = new{T}(
    0,
    0,
    :notset,
    zero(T),
    T[],
    Int[],
    Int[],
    T[],
    Int[],
    Int[],
    T[],
    T[],
    T[],
    T[],
    T[],
    nothing,
    nothing,
    nothing,
    nothing,
    nothing,
    String[],
    String[],
    Dict{String, Int}(),
    Dict{String, Int}(),
    VariableType[],
    RowType[],
  )
end

QPSData() = QPSData{Float64}()

_pos_inf(::Type{T}) where {T <: AbstractFloat} = T(Inf)
_pos_inf(::Type{Rational{I}}) where {I <: Integer} = one(I) // zero(I)
function _pos_inf(::Type{T}) where {T <: Real}
  if applicable(typemax, T)
    m = typemax(T)
    isinf(m) && return m
  end
  throw(
    ArgumentError(
      "Scalar type $T cannot represent infinite bounds; use an AbstractFloat or Rational type",
    ),
  )
end
_neg_inf(::Type{T}) where {T <: Real} = -_pos_inf(T)

function _parse_val(::Type{T}, s::AbstractString) where {T <: Real}
  if occursin('D', s) || occursin('d', s)
    return parse(T, replace(s, 'D' => 'e', 'd' => 'e'))
  end
  return parse(T, s)
end

_parse_val(::Type{Rational{I}}, s::AbstractString) where {I <: Integer} = _parse_rational(I, s)

function _parse_rational(::Type{I}, raw::AbstractString) where {I <: Integer}
  s = strip(raw)
  isempty(s) && throw(ArgumentError("cannot parse empty string as Rational{$I}"))
  occursin("//", s) && return parse(Rational{I}, s)

  sgn = 1
  idx = firstindex(s)
  if s[idx] == '+'
    idx = nextind(s, idx)
  elseif s[idx] == '-'
    sgn = -1
    idx = nextind(s, idx)
  end
  idx > lastindex(s) && throw(ArgumentError("invalid rational literal: $(repr(raw))"))
  body = SubString(s, idx)

  exp_idx = findfirst(c -> (c == 'e' || c == 'E' || c == 'd' || c == 'D'), body)
  if exp_idx === nothing
    mant = body
    exp_val = 0
  else
    mant = SubString(body, 1, prevind(body, exp_idx))
    exp_str = SubString(body, nextind(body, exp_idx))
    exp_val = parse(Int, exp_str)
  end

  dot_idx = findfirst(==('.'), mant)
  if dot_idx === nothing
    int_str = mant
    frac_str = SubString(mant, 1, 0)
  else
    int_str = SubString(mant, 1, prevind(mant, dot_idx))
    frac_str = SubString(mant, nextind(mant, dot_idx))
  end

  (isempty(int_str) && isempty(frac_str)) &&
    throw(ArgumentError("invalid rational literal: $(repr(raw))"))
  (all(c -> '0' <= c <= '9', int_str) && all(c -> '0' <= c <= '9', frac_str)) ||
    throw(ArgumentError("invalid rational literal: $(repr(raw))"))

  nfrac = length(frac_str)
  int_part = isempty(int_str) ? BigInt(0) : parse(BigInt, int_str)
  frac_part = isempty(frac_str) ? BigInt(0) : parse(BigInt, frac_str)
  big_num = int_part * (BigInt(10)^nfrac) + frac_part
  iszero(big_num) && return zero(I) // one(I)
  sgn < 0 && (big_num = -big_num)

  shift = exp_val - nfrac
  big_rat = if shift >= 0
    (big_num * (BigInt(10)^shift)) // BigInt(1)
  else
    big_num // (BigInt(10)^(-shift))
  end
  return I === BigInt ? big_rat : Rational{I}(I(numerator(big_rat)), I(denominator(big_rat)))
end

abstract type MPSFormat end
struct FixedMPS <: MPSFormat end
struct FreeMPS <: MPSFormat end

"""
    MPSCard{Format}

Data structure for parsing a single line of an MPS file.
"""
mutable struct MPSCard{Format <: MPSFormat}
  nline::Int       # Line number
  iscomment::Bool  # Is this line a comment/empty line?
  isheader::Bool   # Is this line a section header?

  nfields::Int  # Number of fields that were read

  # MPS fields
  f1::String
  f2::String
  f3::String
  f4::String
  f5::String
  f6::String
end

# Section headers
# Additional sections may be added
# By convention, all sections should correspond to non-negative integers
const ENDATA = 0
const NAME = 1
const OBJSENSE = 2
const ROWS = 3
const COLUMNS = 4
const RHS = 5
const BOUNDS = 6
const RANGES = 7
const QUADOBJ = 8
const OBJECT_BOUND = 10

const SECTION_HEADERS = Dict{String, Int}(
  "ENDATA" => ENDATA,
  "NAME" => NAME,
  "OBJSENSE" => OBJSENSE,  # Free MPS only
  "ROWS" => ROWS,
  "COLUMNS" => COLUMNS,
  "RHS" => RHS,
  "BOUNDS" => BOUNDS,
  "RANGES" => RANGES,
  "QUADOBJ" => QUADOBJ,
  "QMATRIX" => QUADOBJ,
  "OBJECT BOUND" => OBJECT_BOUND,  # SIF only
)

"""
    section_header(s::String)

Return the section corresponding to `s`.

Throws an error if `s` is not a recognized section header.
"""
function section_header(s::String)
  sec = get(SECTION_HEADERS, s, -1)
  (sec >= 0) || error("Un-recognized section header: $s")

  return sec
end

"""
    read_card!(card::MPSCard{FixedMPS}, ln::String)

Read the fields in `ln` into `card`.
"""
function read_card!(card::MPSCard{FixedMPS}, ln::String)
  l = length(ln)
  if l == 0 || ln[1] == '*' || ln[1] == '&'
    # This line is an empty line, or it is a comment
    card.iscomment = true
    card.isheader = false
    card.nfields = 0

    return card
  end

  if !isspace(ln[1])
    # This line is a section header
    card.iscomment = false
    card.isheader = true
    card.nfields = 1

    # This only works for fixed MPS; free format is not supported yet
    s = split(ln)
    card.f1 = String(s[1])
    # Read name, if applicable
    if card.f1 == "NAME"
      card.f2 = String(strip(ln[15:end]))
      card.nfields = 2
    elseif card.f1 == "OBJECT"
      # Check that this is a "OBJECT BOUND" line
      if s[2] == "BOUND"
        card.f1 = "OBJECT BOUND"
      else
        error("Unrecognized section header: $ln")
      end
    end

    return card
  end

  # Regular card
  card.iscomment = false
  card.isheader = false

  # Read fields
  # First field
  if l >= 3
    card.f1 = strip(String(ln[2:3]))
    card.nfields = 1
  else
    error("Short line\n$ln")
  end

  # Second field
  if 5 <= l <= 12
    card.f2 = strip(String(ln[5:end]))
    card.nfields = 2
  elseif l >= 13
    card.f2 = strip(String(ln[5:12]))
    card.nfields = 2
  end

  # Third field
  if 15 <= l <= 22
    card.f3 = strip(String(ln[15:end]))
    card.nfields = 3
  elseif l >= 23
    card.f3 = strip(String(ln[15:22]))
    card.nfields = 3
  end

  # Fourth field
  if 25 <= l <= 36
    card.f4 = strip(String(ln[25:end]))
    card.nfields = 4
  elseif l >= 37
    card.f4 = strip(String(ln[25:36]))
    card.nfields = 4
  end

  # Fifth field
  if 40 <= l <= 47
    card.f5 = strip(String(ln[40:end]))
    card.nfields = 5
  elseif l >= 48
    card.f5 = strip(String(ln[40:47]))
    card.nfields = 5
  end

  # Sixth field
  if 50 <= l <= 61
    card.f6 = strip(String(ln[50:end]))
    card.nfields = 6
  elseif l >= 62
    card.f6 = strip(String(ln[50:61]))
    card.nfields = 6
  end

  # If first field was empty, shift all fields to the left
  if length(card.f1) == 0
    card.f1 = card.f2
    card.f2 = card.f3
    card.f3 = card.f4
    card.f4 = card.f5
    card.f5 = card.f6
    card.nfields -= 1
  end

  return card
end

"""
    read_card!(card::MPSCard{FreeMPS}, ln::String)

Read the fields in `ln` into `card`.
"""
function read_card!(card::MPSCard{FreeMPS}, ln::String)
  l = length(ln)
  if l == 0 || ln[1] == '*' || ln[1] == '&'
    # This line is an empty line, or it is a comment
    card.iscomment = true
    card.isheader = false
    card.nfields = 0

  elseif !isspace(ln[1])
    # This line is a section header
    card.iscomment = false
    card.isheader = true
    card.nfields = 1

    # Read section header
    s = split(ln)
    card.f1 = String(s[1])
    # Read name, if applicable
    if card.f1 == "NAME"
      card.f2 = length(s) >= 2 ? s[2] : ""
      card.nfields = 2
    elseif card.f1 == "OBJECT"
      if s[2] == "BOUND"
        # OBJECT BOUND line
        card.f1 = "OBJECT BOUND"
      else
        error("Unrecognized section header: $ln")
      end
    end

  else
    # Regular card
    card.iscomment = false
    card.isheader = false

    # Read fields
    s = split(ln)
    l = length(s)  # Total number of fields
    if l == 0
      # Empty line
      card.iscomment = true
      card.isheader = false
      card.nfields = 0
      return card
    end

    l <= 6 || error("Too many fields in line.\n$ln")
    card.nfields = l

    if l >= 1
      card.f1 = s[1]
    end

    if l >= 2
      card.f2 = s[2]
    end

    if l >= 3
      card.f3 = s[3]
    end

    if l >= 4
      card.f4 = s[4]
    end

    if l >= 5
      card.f5 = s[5]
    end

    if l >= 6
      card.f6 = s[6]
    end
  end

  return card
end

function read_objsense_line!(qps::QPSData, card::MPSCard)
  if card.f1 == "MIN"
    qps.objsense = :min
  elseif card.f1 == "MAX"
    qps.objsense = :max
  else
    error("Unrecognized objective sense: $(card.f1)")
  end
  return nothing
end

"""
    read_rows_line
"""
function read_rows_line!(qps::QPSData{T}, card::MPSCard) where {T <: Real}
  # Sanity check
  card.nfields >= 2 || error("Line $(card.nline) contains only $(card.nfields) fields")

  rtype = row_type(card.f1)
  rowname = card.f2

  if rtype == RTYPE_Objective
    # Objective row
    if qps.objname === nothing
      # Record objective
      qps.objname = rowname
      qps.conindices[rowname] = 0
      @info "Using '$rowname' as objective (l. $(card.nline))"
    else
      # Record name but ignore input
      @warn "Detected rim objective row $rowname at line $(card.nline)"
      qps.conindices[rowname] = -1
    end

    return nothing
  end

  # Regular row
  ncon = qps.ncon + 1
  ridx = get!(qps.conindices, rowname, ncon)
  ridx == ncon || error("Duplicate row name $rowname at line $(card.nline)")
  qps.ncon += 1

  # Record row sense
  push!(qps.contypes, rtype)
  push!(qps.connames, rowname)

  # Populate default values for right-hand sides
  # TODO: it would be more efficient to allocate memory only once
  if rtype == RTYPE_EqualTo
    push!(qps.lcon, zero(T))
    push!(qps.ucon, zero(T))
  elseif rtype == RTYPE_GreaterThan
    push!(qps.lcon, zero(T))
    push!(qps.ucon, _pos_inf(T))
  elseif rtype == RTYPE_LessThan
    push!(qps.lcon, _neg_inf(T))
    push!(qps.ucon, zero(T))
  end

  return nothing
end

function read_columns_line!(
  qps::QPSData{T},
  card::MPSCard,
  lvar_has_bnd::Vector{Bool},
  uvar_has_bnd::Vector{Bool};
  integer_section::Bool = false,
) where {T <: Real}
  # Sanity check
  card.nfields >= 3 || error("Line $(card.nline) contains only $(card.nfields) fields")

  varname = card.f1
  nvar = qps.nvar + 1
  # Get column index
  col = get!(qps.varindices, varname, nvar)
  if col == nvar
    # new variable
    qps.nvar += 1
    push!(qps.varnames, varname)
    push!(qps.c, zero(T))

    # Record variable type
    push!(qps.vartypes, (integer_section ? VTYPE_Marked : VTYPE_Continuous))

    # Populate placeholder variable bounds
    push!(qps.lvar, zero(T))
    push!(qps.uvar, _pos_inf(T))
    push!(lvar_has_bnd, false)
    push!(uvar_has_bnd, false)
  end

  fun = card.f2
  val = _parse_val(T, card.f3)

  row = get(qps.conindices, fun, -2)
  if row == 0
    # Objective
    qps.c[col] = val
  elseif row == -1
    # Rim objective, ignore this input
    @error "Ignoring coefficient ($fun, $varname) with value $val at line $(card.nline)"
  elseif row > 0
    # Record coefficient
    push!(qps.arows, row)
    push!(qps.acols, col)
    push!(qps.avals, val)
  else
    # This row was not declared
    error("Unknown row $fun at line $(card.nline)")
  end

  card.nfields >= 5 || return nothing

  # Read second par of the fields
  fun = card.f4
  val = _parse_val(T, card.f5)

  row = get(qps.conindices, fun, -2)
  if row == 0
    # Objective
    qps.c[col] = val
  elseif row == -1
    # Rim objective, ignore this input
    @error "Ignoring coefficient ($fun, $varname) with value $val at line $(card.nline)"
  elseif row > 0
    # Record coefficient
    push!(qps.arows, row)
    push!(qps.acols, col)
    push!(qps.avals, val)
  else
    # This row was not declared
    error("Unknown row $fun at line $(card.nline)")
  end

  return nothing
end

function read_rhs_line!(qps::QPSData{T}, card::MPSCard) where {T <: Real}
  # Sanity check
  card.nfields >= 3 || error("Line $(card.nline) contains only $(card.nfields) fields")

  rhs = card.f1
  if qps.rhsname === nothing
    # Record this as the RHS
    qps.rhsname = rhs
    @info "Using '$rhs' as RHS (l. $(card.nline))"
  elseif qps.rhsname != rhs
    # Rim RHS, ignore this line
    @error "Skipping line $(card.nline) with rim RHS $rhs"
    return nothing
  end

  fun = card.f2
  val = _parse_val(T, card.f3)
  row = get(qps.conindices, fun, -2)
  if row == 0
    # Objective row
    qps.c0 = -val
  elseif row == -1
    # Rim objective, ignore this input
    @error "Ignoring RHS for rim objective $fun at line $(card.nline)"
  elseif row > 0
    rtype = qps.contypes[row]
    if rtype == RTYPE_EqualTo
      qps.lcon[row] = val
      qps.ucon[row] = val
    elseif rtype == RTYPE_LessThan
      qps.ucon[row] = val
    elseif rtype == RTYPE_GreaterThan
      qps.lcon[row] = val
    end
  else
    # This row was not declared
    error("Unknown row $fun.")
  end

  card.nfields >= 5 || return nothing

  fun = card.f4
  val = _parse_val(T, card.f5)
  row = get(qps.conindices, fun, -2)
  if row == 0
    # Objective row
    qps.c0 = -val
  elseif row == -1
    # Rim objective, ignore this input
    @error "Ignoring RHS for rim objective $fun at line $(card.nline)"
  elseif row > 0
    rtype = qps.contypes[row]
    if rtype == RTYPE_EqualTo
      qps.lcon[row] = val
      qps.ucon[row] = val
    elseif rtype == RTYPE_LessThan
      qps.ucon[row] = val
    elseif rtype == RTYPE_GreaterThan
      qps.lcon[row] = val
    end
  else
    # This row was not declared
    error("Unknown row $fun")
  end

  return nothing
end

"""


```
row type       sign of r       h          u
----------------------------------------------
    G            + or -         b        b + |r|
    L            + or -       b - |r|      b
    E              +            b        b + |r|
    E              -          b - |r|      b
```
"""
function read_ranges_line!(qps::QPSData{T}, card::MPSCard) where {T <: Real}
  # Sanity check
  card.nfields >= 3 || error("Line $(card.nline) contains only $(card.nfields) fields")

  rng = card.f1
  if qps.rngname === nothing
    # Record this as the RANGES
    qps.rngname = rng
    @info "Using '$rng' as RANGES (l. $(card.nline))"
  elseif qps.rngname != rng
    # Rim RANGES, ignore this line
    @error "Skipping line $(card.nline) with rim RANGES $rng"
    return nothing
  end

  rowname = card.f2
  val = _parse_val(T, card.f3)
  row = get(qps.conindices, rowname, -2)
  if row == 0 || row == -1
    # Objective row
    error("Encountered objective row $rowname in RANGES section")
  elseif row > 0
    rtype = qps.contypes[row]
    if rtype == RTYPE_EqualTo
      if val >= zero(T)
        qps.ucon[row] += val
      else
        qps.lcon[row] += val
      end
    elseif rtype == RTYPE_LessThan
      qps.lcon[row] = qps.ucon[row] - abs(val)
    elseif rtype == RTYPE_GreaterThan
      qps.ucon[row] = qps.lcon[row] + abs(val)
    end
  else
    # This row was not declared
    error("Unknown row $rowname.")
  end

  card.nfields >= 5 || return nothing

  rowname = card.f4
  val = _parse_val(T, card.f5)
  row = get(qps.conindices, rowname, -2)
  if row == 0 || row == -1
    # Objective row
    error("Encountered objective row $rowname in RANGES section")
  elseif row > 0
    rtype = qps.contypes[row]
    if rtype == RTYPE_EqualTo
      if val >= zero(T)
        qps.ucon[row] += val
      else
        qps.lcon[row] += val
      end
    elseif rtype == RTYPE_LessThan
      qps.lcon[row] = qps.ucon[row] - abs(val)
    elseif rtype == RTYPE_GreaterThan
      qps.ucon[row] = qps.lcon[row] + abs(val)
    end
  else
    # This row was not declared
    error("Unknown row $rowname.")
  end

  return nothing
end

function read_bounds_line!(
  qps::QPSData{T},
  card::MPSCard,
  lvar_has_bnd::Vector{Bool},
  uvar_has_bnd::Vector{Bool},
) where {T <: Real}
  # Sanity check
  card.nfields >= 3 || error("Line $(card.nline) contains only $(card.nfields) fields")

  bnd = card.f2
  if qps.bndname === nothing
    # Record this as the BOUNDS
    qps.bndname = bnd
    @info "Using '$bnd' as BOUNDS (l. $(card.nline))"
  elseif qps.bndname != bnd
    # Rim BOUNDS, ignore this line
    @error "Skipping line $(card.nline) with rim bound $bnd"
    return nothing
  end

  varname = card.f3
  col = get(qps.varindices, varname, 0)
  col > 0 || error("Unknown column $varname")

  btype = card.f1

  if btype == "FR"
    qps.lvar[col] = _neg_inf(T)
    qps.uvar[col] = _pos_inf(T)
    lvar_has_bnd[col] = true
    uvar_has_bnd[col] = true
    return nothing
  elseif btype == "MI"
    qps.lvar[col] = _neg_inf(T)
    lvar_has_bnd[col] = true
    return nothing
  elseif btype == "PL"
    qps.uvar[col] = _pos_inf(T)
    uvar_has_bnd[col] = true
    return nothing
  elseif btype == "BV"
    qps.vartypes[col] = VTYPE_Binary
    qps.lvar[col] = zero(T)
    qps.uvar[col] = one(T)
    lvar_has_bnd[col] = true
    uvar_has_bnd[col] = true
    return nothing
  elseif btype == "SC"
    # TODO: warning?
    error("Semi-continuous variables are currently not supported")
    return nothing
  end

  card.nfields >= 4 || error("At least 4 fields are required for $btype bounds")
  val = _parse_val(T, card.f4)

  if btype == "LO"
    qps.lvar[col] = val
    lvar_has_bnd[col] = true
  elseif btype == "UP"
    qps.uvar[col] = val
    uvar_has_bnd[col] = true
  elseif btype == "FX"
    qps.lvar[col] = val
    qps.uvar[col] = val
    lvar_has_bnd[col] = true
    uvar_has_bnd[col] = true
  elseif btype == "LI"
    # Integer variable
    qps.vartypes[col] = VTYPE_Integer
    qps.lvar[col] = val
    lvar_has_bnd[col] = true
  elseif btype == "UI"
    # Integer variable
    qps.vartypes[col] = VTYPE_Integer
    qps.uvar[col] = val
    uvar_has_bnd[col] = true
  end

  return nothing
end

function read_quadobj_line!(qps::QPSData{T}, card::MPSCard) where {T <: Real}
  # Sanity check
  card.nfields >= 3 || error("Line $(card.nline) contains only $(card.nfields) fields")

  colname = card.f1
  rowname = card.f2
  val = _parse_val(T, card.f3)

  col = get(qps.varindices, colname, 0)
  col > 0 || error("Unknown variable $colname")
  row = get(qps.varindices, rowname, 0)
  row > 0 || error("Unknown variable $rowname")

  push!(qps.qcols, col)
  push!(qps.qrows, row)
  push!(qps.qvals, val)

  return nothing
end

readqps(filename::AbstractString; mpsformat::Symbol = :free) =
  readqps(Float64, filename; mpsformat = mpsformat)

function readqps(::Type{T}, filename::AbstractString; mpsformat::Symbol = :free) where {T <: Real}
  open(filename, "r") do qps
    return readqps(T, qps; mpsformat = mpsformat)
  end
end

function _maybe_seekstart(qps::IO)
  try
    seekstart(qps)
  catch err
    if !(err isa MethodError || err isa ArgumentError || err isa SystemError)
      rethrow()
    end
  end
  return nothing
end

readqps(qps::IO; mpsformat::Symbol = :free) = readqps(Float64, qps; mpsformat = mpsformat)

function readqps(::Type{T}, qps::IO; mpsformat::Symbol = :free) where {T <: Real}
  name_section_read = false
  objsense_section_read = false
  rows_section_read = false
  columns_section_read = false
  rhs_section_read = false
  bounds_section_read = false
  ranges_section_read = false
  quadobj_section_read = false
  endata_read = false

  integer_section = false

  sec = -1

  if mpsformat == :fixed
    Tf = FixedMPS
  elseif mpsformat == :free
    Tf = FreeMPS
  else
    error("Unsupported format: $mpsformat")
  end

  card = MPSCard{Tf}(0, false, false, 0, "", "", "", "", "", "")

  qpsdat = QPSData{T}()
  lvar_has_bnd = Bool[]
  uvar_has_bnd = Bool[]

  _maybe_seekstart(qps)
  while !eof(qps)
    line = readline(qps)
    read_card!(card, line)

    card.nline += 1

    card.iscomment && continue

    if card.isheader
      sec = section_header(card.f1)
      if sec == NAME
        name_section_read && error("more than one NAME section specified")
        qpsdat.name = card.f2
        name_section_read = true
        @info "Using '$(qpsdat.name)' as NAME (l. $(card.nline))"
      elseif sec == OBJSENSE
        objsense_section_read && error("more than one OBJSENSE section specified")
        objsense_section_read = true
      elseif sec == ROWS
        rows_section_read && error("more than one ROWS section specified")
        rows_section_read = true
      elseif sec == COLUMNS
        columns_section_read && error("more than one COLUMNS section specified")
        rows_section_read || error("ROWS section must come before COLUMNS section")
        columns_section_read = true
      elseif sec == RHS
        rhs_section_read && error("more than one RHS section specified")
        rows_section_read || error("ROWS section must come before RHS section")
        columns_section_read || error("COLUMNS section must come before RHS section")
        ranges_section_read && error("RHS section must come before RANGES section")
        rhs_section_read = true
      elseif sec == BOUNDS
        bounds_section_read && error("more than one BOUNDS section specified")
        columns_section_read || error("COLUMNS section must come before BOUNDS section")
        bounds_section_read = true
      elseif sec == RANGES
        rows_section_read || error("ROWS section must come before RHS section")
        columns_section_read || error("COLUMNS section must come before RHS section")
        ranges_section_read && error("more than one RANGES section specified")
        ranges_section_read = true
      elseif sec == QUADOBJ
        quadobj_section_read && error("more than one QUADOBJ section specified")
        columns_section_read || error("COLUMNS section must come before QUADOBJ section")
        quadobj_section_read = true
      elseif sec == ENDATA
        endata_read && error("more than one ENDATA section specified")
        endata_read = true
        break
      elseif sec == OBJECT_BOUND
        # Do nothing
      end
      continue
    end

    # Line is not a comment/empty line, nor a section header
    if sec == OBJSENSE
      # Parse objective sense
      read_objsense_line!(qpsdat, card)
    elseif sec == ROWS
      read_rows_line!(qpsdat, card)
    elseif sec == COLUMNS
      # Check if card is marker
      if card.f2 == "'MARKER'"
        if card.f3 == "'INTORG'"
          integer_section = true
        elseif card.f3 == "'INTEND'"
          integer_section = false
        else
          @error "Ignoring marker $(card.f3) at line $(card.nline)"
        end
        continue
      end
      read_columns_line!(
        qpsdat,
        card,
        lvar_has_bnd,
        uvar_has_bnd;
        integer_section = integer_section,
      )
    elseif sec == RHS
      read_rhs_line!(qpsdat, card)
    elseif sec == BOUNDS
      read_bounds_line!(qpsdat, card, lvar_has_bnd, uvar_has_bnd)
    elseif sec == RANGES
      read_ranges_line!(qpsdat, card)
    elseif sec == QUADOBJ
      read_quadobj_line!(qpsdat, card)
    else
      error("Unexpected section $sec in line\n$line")
    end
  end

  endata_read || @error("reached end of file before ENDATA section")

  # Finalize variable bounds
  # All marked integer variables with no explicit bounds
  # are converted to Integer variables with bounds [0, 1]
  for j = 1:(qpsdat.nvar)
    vt = qpsdat.vartypes[j]
    has_l = lvar_has_bnd[j]
    has_u = uvar_has_bnd[j]
    if !has_l && !has_u
      # Set default bounds
      qpsdat.lvar[j] = zero(T)
      qpsdat.uvar[j] = (vt == VTYPE_Marked) ? one(T) : _pos_inf(T)
    elseif !has_l && has_u
      # Only an upper bound was specified
      # Set lower bound to zero, unless upper bound is negative
      if qpsdat.uvar[j] < zero(T)
        qpsdat.lvar[j] = _neg_inf(T)
      else
        qpsdat.lvar[j] = zero(T)
      end
    elseif has_l && !has_u
      # Only a lower bound was specified
      # Set default upper bound
      qpsdat.uvar[j] = _pos_inf(T)
    end

    # Set correct variable type
    if vt == VTYPE_Marked
      qpsdat.vartypes[j] = VTYPE_Integer
    end
  end

  return qpsdat
end
