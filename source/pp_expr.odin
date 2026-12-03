package main

// The constant expression of #if and #elif (ISO/IEC 9899:2011 6.10.1). Values
// are intmax_t or uintmax_t, 64 bits here. Every identifier left after macro
// expansion is 0, and defined X and defined(X) are 1 or 0 before expansion.

@(private = "file")
Value :: struct {
	bits:     u64, // two's complement
	unsigned: bool,
}

@(private = "file")
EvalToken :: struct {
	kind:  TokenKind,
	span:  Span,
	value: Value, // Integer and Char
}

@(private = "file")
Eval :: struct {
	pp:     ^Preprocessor,
	tokens: []EvalToken,
	pos:    int,
	span:   Span, // where to report errors that have no token
	failed: bool,
}

// eval_if reads the rest of the directive line as an expression and returns
// whether it is true. Errors are reported and make it false.
eval_if :: proc(pp: ^Preprocessor, span: Span) -> bool {
	line := collect_line(pp)
	if len(line) == 0 {
		diag_error(pp.diags, span, "#if with no expression")
		return false
	}
	tokens := make([dynamic]EvalToken, context.temp_allocator)
	eval := Eval{pp = pp, span = span}

	// The expansion borrows the frames and the pending spacing.
	saved_line_start, saved_space := pp.pending_line_start, pp.pending_space
	defer {
		pp.pending_line_start, pp.pending_space = saved_line_start, saved_space
	}

	i := 0
	for i < len(line) {
		token := line[i]
		if is_identifier_like(token) && pp_text(pp, token) == "defined" {
			i += 1
			paren := i < len(line) && line[i].kind == .LParen
			if paren {
				i += 1
			}
			if i >= len(line) || !is_identifier_like(line[i]) {
				diag_error(pp.diags, token.span, "operator \"defined\" requires an identifier")
				return false
			}
			key, _ := ident_key(pp, line[i])
			_, defined := pp.macros[key]
			i += 1
			if paren {
				if i >= len(line) || line[i].kind != .RParen {
					diag_error(pp.diags, token.span, "missing ')' after \"defined\"")
					return false
				}
				i += 1
			}
			append(&tokens, EvalToken{kind = .Integer, span = token.span, value = Value{bits = defined ? 1 : 0}})
			continue
		}
		floor := len(pp.frames)
		if try_expand(pp, token) {
			for {
				expanded, ok := next_from_frames(pp, floor)
				if !ok {
					break
				}
				if !convert(&eval, expanded, &tokens) {
					return false
				}
			}
		} else if !convert(&eval, token, &tokens) {
			return false
		}
		i += 1
	}

	eval.tokens = tokens[:]
	if len(eval.tokens) == 0 {
		diag_error(pp.diags, span, "#if with no expression")
		return false
	}
	value := parse_ternary(&eval, true)
	if !eval.failed && eval.pos < len(eval.tokens) {
		fail(&eval, eval.tokens[eval.pos].span, "missing binary operator before token \"%s\"", span_string(pp.diags.manager, eval.tokens[eval.pos].span))
	}
	return !eval.failed && value.bits != 0
}

@(private = "file")
convert :: proc(eval: ^Eval, token: Token, out: ^[dynamic]EvalToken) -> bool {
	pp := eval.pp
	location := pp_location(token)
	#partial switch token.kind {
	case .Identifier:
		append(out, EvalToken{kind = .Integer, span = location})
	case .Integer:
		number, error := number_parse(pp_text(pp, token))
		if problem, failed := error.?; failed {
			diag_error(pp.diags, location, "%s", problem.message)
			return false
		}
		unsigned := number.int_suffix == .U || number.int_suffix == .UL || number.int_suffix == .ULL
		unsigned ||= number.value > u64(max(i64))
		append(out, EvalToken{kind = .Integer, span = location, value = Value{bits = number.value, unsigned = unsigned}})
	case .Char:
		append(out, EvalToken{kind = .Integer, span = location, value = Value{bits = token.value}})
	case .Float:
		diag_error(pp.diags, location, "floating constant in preprocessor expression")
		return false
	case .String:
		diag_error(pp.diags, location, "string literal in preprocessor expression")
		return false
	case:
		if token_is_keyword(token.kind) {
			append(out, EvalToken{kind = .Integer, span = location})
		} else {
			append(out, EvalToken{kind = token.kind, span = location})
		}
	}
	return true
}

@(private = "file")
fail :: proc(eval: ^Eval, span: Span, format: string, args: ..any) {
	if !eval.failed {
		diag_error(eval.pp.diags, span, format, ..args)
	}
	eval.failed = true
}

@(private = "file")
peek_kind :: proc(eval: ^Eval) -> TokenKind {
	if eval.pos >= len(eval.tokens) {
		return .Eof
	}
	return eval.tokens[eval.pos].kind
}

@(private = "file")
here :: proc(eval: ^Eval) -> Span {
	if eval.pos < len(eval.tokens) {
		return eval.tokens[eval.pos].span
	}
	if len(eval.tokens) > 0 {
		return eval.tokens[len(eval.tokens) - 1].span
	}
	return eval.span
}

@(private = "file")
parse_ternary :: proc(eval: ^Eval, evaluated: bool) -> Value {
	condition := parse_binary(eval, 1, evaluated)
	if eval.failed || peek_kind(eval) != .Question {
		return condition
	}
	eval.pos += 1
	truth := condition.bits != 0
	a := parse_ternary(eval, evaluated && truth)
	if eval.failed {
		return {}
	}
	if peek_kind(eval) != .Colon {
		fail(eval, here(eval), "'?' without following ':' in preprocessor expression")
		return {}
	}
	eval.pos += 1
	b := parse_ternary(eval, evaluated && !truth)
	unsigned := a.unsigned || b.unsigned
	chosen := truth ? a : b
	return Value{bits = chosen.bits, unsigned = unsigned}
}

@(private = "file")
precedence :: proc(kind: TokenKind) -> int {
	#partial switch kind {
	case .PipePipe:
		return 1
	case .AmpAmp:
		return 2
	case .Pipe:
		return 3
	case .Caret:
		return 4
	case .Amp:
		return 5
	case .EqEq, .NotEq:
		return 6
	case .Lt, .Gt, .Le, .Ge:
		return 7
	case .Shl, .Shr:
		return 8
	case .Plus, .Minus:
		return 9
	case .Star, .Slash, .Percent:
		return 10
	}
	return 0
}

@(private = "file")
boolean :: proc(b: bool) -> Value {
	return Value{bits = b ? 1 : 0}
}

@(private = "file")
parse_binary :: proc(eval: ^Eval, min_precedence: int, evaluated: bool) -> Value {
	lhs := parse_unary(eval, evaluated)
	for !eval.failed {
		kind := peek_kind(eval)
		level := precedence(kind)
		if level == 0 || level < min_precedence {
			break
		}
		operator_span := eval.tokens[eval.pos].span
		eval.pos += 1
		if kind == .AmpAmp || kind == .PipePipe {
			// The right side of && and || is not evaluated when the left side
			// decides, so a division by zero there is no error.
			decided := kind == .AmpAmp ? lhs.bits == 0 : lhs.bits != 0
			rhs := parse_binary(eval, level + 1, evaluated && !decided)
			if kind == .AmpAmp {
				lhs = boolean(lhs.bits != 0 && rhs.bits != 0)
			} else {
				lhs = boolean(lhs.bits != 0 || rhs.bits != 0)
			}
			continue
		}
		rhs := parse_binary(eval, level + 1, evaluated)
		if eval.failed {
			return {}
		}
		lhs = apply_binary(eval, kind, lhs, rhs, operator_span, evaluated)
	}
	return lhs
}

@(private = "file")
apply_binary :: proc(eval: ^Eval, kind: TokenKind, a, b: Value, span: Span, evaluated: bool) -> Value {
	// Shifts keep the type of the left side. Everything else uses the usual
	// arithmetic conversions: unsigned if either side is.
	unsigned := a.unsigned || b.unsigned
	x, y := a.bits, b.bits
	sx, sy := i64(x), i64(y)
	#partial switch kind {
	case .Plus:
		return Value{bits = x + y, unsigned = unsigned}
	case .Minus:
		return Value{bits = x - y, unsigned = unsigned}
	case .Star:
		return Value{bits = x * y, unsigned = unsigned}
	case .Slash, .Percent:
		if y == 0 {
			if evaluated {
				fail(eval, span, "division by zero in preprocessor expression")
			}
			return {}
		}
		if unsigned {
			return Value{bits = kind == .Slash ? x / y : x % y, unsigned = true}
		}
		if sy == -1 {
			return Value{bits = kind == .Slash ? -x : 0}
		}
		return Value{bits = u64(kind == .Slash ? sx / sy : sx % sy)}
	case .Shl, .Shr:
		left := kind == .Shl
		count := sy
		if !b.unsigned && count < 0 {
			left = !left
			count = -count
		}
		if b.unsigned && y > 64 {
			count = 64
		}
		if count >= 64 {
			if !left && !a.unsigned && sx < 0 {
				return Value{bits = max(u64)}
			}
			return Value{unsigned = a.unsigned}
		}
		if left {
			return Value{bits = x << u64(count), unsigned = a.unsigned}
		}
		if a.unsigned {
			return Value{bits = x >> u64(count), unsigned = true}
		}
		return Value{bits = u64(sx >> u64(count))}
	case .Lt:
		return boolean(unsigned ? x < y : sx < sy)
	case .Gt:
		return boolean(unsigned ? x > y : sx > sy)
	case .Le:
		return boolean(unsigned ? x <= y : sx <= sy)
	case .Ge:
		return boolean(unsigned ? x >= y : sx >= sy)
	case .EqEq:
		return boolean(x == y)
	case .NotEq:
		return boolean(x != y)
	case .Amp:
		return Value{bits = x & y, unsigned = unsigned}
	case .Caret:
		return Value{bits = x ~ y, unsigned = unsigned}
	case .Pipe:
		return Value{bits = x | y, unsigned = unsigned}
	}
	return {}
}

@(private = "file")
parse_unary :: proc(eval: ^Eval, evaluated: bool) -> Value {
	if eval.failed {
		return {}
	}
	if eval.pos >= len(eval.tokens) {
		fail(eval, here(eval), "expected an expression in #if")
		return {}
	}
	token := eval.tokens[eval.pos]
	#partial switch token.kind {
	case .Plus:
		eval.pos += 1
		return parse_unary(eval, evaluated)
	case .Minus:
		eval.pos += 1
		v := parse_unary(eval, evaluated)
		return Value{bits = -v.bits, unsigned = v.unsigned}
	case .Tilde:
		eval.pos += 1
		v := parse_unary(eval, evaluated)
		return Value{bits = ~v.bits, unsigned = v.unsigned}
	case .Bang:
		eval.pos += 1
		v := parse_unary(eval, evaluated)
		return boolean(v.bits == 0)
	case .Integer:
		eval.pos += 1
		return token.value
	case .LParen:
		eval.pos += 1
		v := parse_ternary(eval, evaluated)
		if eval.failed {
			return {}
		}
		if peek_kind(eval) != .RParen {
			fail(eval, token.span, "missing ')' in preprocessor expression")
			return {}
		}
		eval.pos += 1
		return v
	}
	fail(eval, token.span, "token \"%s\" is not valid in a preprocessor expression", span_string(eval.pp.diags.manager, token.span))
	return {}
}
