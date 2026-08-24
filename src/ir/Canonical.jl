"""
    Canonical JSON — the wire contract.

RFC-8785-style canonical form, byte-stable across targets:
  - object keys sorted by UTF-8 byte order
  - no insignificant whitespace between tokens
  - integers only (floats refused)
  - UTF-8

This is gate 1's foundation: a `.valoric` document and its re-serialization are
byte-identical, so a hash of one is a hash of the other.
"""
module Canonical

export encode, parse

using JSON3, StructTypes

# --- encode: Julia values → canonical JSON bytes ----------------------------

encode(v::Union{Dict,NamedTuple,Vector}, indent::Int=0) = _encode(v, indent)
encode(v::JSON3.Object) = _encode(v, 0)

function _encode(v, ::Int)
    io = IOBuffer()
    write_canon(io, v)
    String(take!(io))
end

write_canon(io, s::String) = write(io, JSON3.write(s))
write_canon(io, n::Integer) = print(io, n)
write_canon(io, b::Bool) = print(io, b)
write_canon(io, ::Nothing) = print(io, "null")

function write_canon(io, d::Union{Dict,NamedTuple})
    write(io, '{')
    ks = sort(collect(string.(keys(d))))
    for (i, k) in enumerate(ks)
        i > 1 && write(io, ',')
        write(io, JSON3.write(k))
        write(io, ':')
        write_canon(io, d[Symbol(k)])
    end
    write(io, '}')
end

function write_canon(io, o::JSON3.Object)
    write(io, '{')
    # JSON3.Object preserves insertion order; sort by key for canonical form.
    pairs = sort(collect(o.pairs), by = p -> String(p.first))
    for (i, (k, v)) in enumerate(pairs)
        i > 1 && write(io, ',')
        write(io, JSON3.write(String(k)))
        write(io, ':')
        write_canon(io, v)
    end
    write(io, '}')
end

function write_canon(io, a::AbstractArray)
    write(io, '[')
    for (i, x) in enumerate(a)
        i > 1 && write(io, ',')
        write_canon(io, x)
    end
    write(io, ']')
end

function write_canon(io, t::Tuple)
    write(io, '[')
    for (i, x) in enumerate(t)
        i > 1 && write(io, ',')
        write_canon(io, x)
    end
    write(io, ']')
end

# --- parse: canonical JSON bytes → JSON3 object -----------------------------

parse(s::String) = JSON3.read(s)
parse(io::IO) = JSON3.read(io)

end # module
