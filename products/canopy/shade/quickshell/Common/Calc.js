.pragma library

// A small expression evaluator for the launcher's calculator.
//
// It is a recursive-descent parser rather than `eval`: the launcher runs whatever
// the user types, and a string handed to a JavaScript evaluator is a string that
// can reach the shell's own scope. Nothing here can do anything but arithmetic.
//
// Grammar:
//   expr    := term (('+' | '-') term)*
//   term    := unary (('*' | '/' | '%') unary)*
//   unary   := ('-' | '+') unary | power
//   power   := primary ('^' unary)?
//   primary := number | ident '(' expr ')' | ident | '(' expr ')'
//
// `^` is right-associative and binds tighter than unary minus, so -2^2 is -4, the
// way every calculator reads it.

var CONSTANTS = {
    "pi": Math.PI,
    "e": Math.E,
    "tau": Math.PI * 2
};

var FUNCTIONS = {
    "sqrt": Math.sqrt,
    "cbrt": Math.cbrt,
    "abs": Math.abs,
    "round": Math.round,
    "floor": Math.floor,
    "ceil": Math.ceil,
    "trunc": Math.trunc,
    "sign": Math.sign,
    "sin": Math.sin,
    "cos": Math.cos,
    "tan": Math.tan,
    "asin": Math.asin,
    "acos": Math.acos,
    "atan": Math.atan,
    "sinh": Math.sinh,
    "cosh": Math.cosh,
    "tanh": Math.tanh,
    "log": Math.log10,
    "log10": Math.log10,
    "log2": Math.log2,
    "ln": Math.log,
    "exp": Math.exp
};

// Functions that take more than one argument, so the parser knows to keep reading
// past the first comma.
var MULTI_ARG = {
    "min": Math.min,
    "max": Math.max,
    "pow": Math.pow,
    "hypot": Math.hypot,
    "atan2": Math.atan2
};

function tokenize(text) {
    const tokens = [];
    let i = 0;
    while (i < text.length) {
        const c = text[i];
        if (c === " " || c === "\t" || c === "\n" || c === "\r") {
            i++;
            continue;
        }
        if (c >= "0" && c <= "9" || c === ".") {
            let j = i;
            while (j < text.length && (text[j] >= "0" && text[j] <= "9" || text[j] === "."))
                j++;
            // An exponent is part of the number only when it is followed by digits,
            // so "2e" stays a number and a stray "e" is not swallowed.
            if (j < text.length && (text[j] === "e" || text[j] === "E")) {
                let k = j + 1;
                if (k < text.length && (text[k] === "+" || text[k] === "-"))
                    k++;
                if (k < text.length && text[k] >= "0" && text[k] <= "9") {
                    while (k < text.length && text[k] >= "0" && text[k] <= "9")
                        k++;
                    j = k;
                }
            }
            const raw = text.substring(i, j);
            const value = Number(raw);
            if (!isFinite(value))
                return null;
            tokens.push({
                "type": "number",
                "value": value
            });
            i = j;
            continue;
        }
        if (c >= "a" && c <= "z" || c >= "A" && c <= "Z" || c === "_") {
            let j = i;
            while (j < text.length && (text[j] >= "a" && text[j] <= "z" || text[j] >= "A" && text[j] <= "Z" || text[j] >= "0" && text[j] <= "9" || text[j] === "_"))
                j++;
            tokens.push({
                "type": "ident",
                "value": text.substring(i, j).toLowerCase()
            });
            i = j;
            continue;
        }
        if ("+-*/%^(),".indexOf(c) !== -1) {
            tokens.push({
                "type": "op",
                "value": c
            });
            i++;
            continue;
        }
        return null;
    }
    return tokens;
}

function Parser(tokens) {
    this.tokens = tokens;
    this.pos = 0;
}

Parser.prototype.peek = function () {
    return this.pos < this.tokens.length ? this.tokens[this.pos] : null;
};

Parser.prototype.next = function () {
    return this.pos < this.tokens.length ? this.tokens[this.pos++] : null;
};

Parser.prototype.expect = function (value) {
    const token = this.next();
    if (!token || token.type !== "op" || token.value !== value)
        throw new Error("expected " + value);
    return token;
};

Parser.prototype.expr = function () {
    let value = this.term();
    for (;;) {
        const token = this.peek();
        if (!token || token.type !== "op" || (token.value !== "+" && token.value !== "-"))
            return value;
        this.next();
        const right = this.term();
        value = token.value === "+" ? value + right : value - right;
    }
};

Parser.prototype.term = function () {
    let value = this.unary();
    for (;;) {
        const token = this.peek();
        if (!token || token.type !== "op" || (token.value !== "*" && token.value !== "/" && token.value !== "%"))
            return value;
        this.next();
        const right = this.unary();
        if (token.value === "*")
            value = value * right;
        else if (token.value === "/")
            value = value / right;
        else
            value = value % right;
    }
};

Parser.prototype.unary = function () {
    const token = this.peek();
    if (token && token.type === "op" && (token.value === "-" || token.value === "+")) {
        this.next();
        const value = this.unary();
        return token.value === "-" ? -value : value;
    }
    return this.power();
};

Parser.prototype.power = function () {
    const base = this.primary();
    const token = this.peek();
    if (token && token.type === "op" && token.value === "^") {
        this.next();
        // Right-associative, and the exponent may carry its own sign.
        return Math.pow(base, this.unary());
    }
    return base;
};

Parser.prototype.primary = function () {
    const token = this.next();
    if (!token)
        throw new Error("unexpected end");
    if (token.type === "number")
        return token.value;
    if (token.type === "op" && token.value === "(") {
        const value = this.expr();
        this.expect(")");
        return value;
    }
    if (token.type === "ident") {
        const name = token.value;
        const following = this.peek();
        if (following && following.type === "op" && following.value === "(") {
            this.next();
            const args = [];
            if (!(this.peek() && this.peek().type === "op" && this.peek().value === ")")) {
                args.push(this.expr());
                while (this.peek() && this.peek().type === "op" && this.peek().value === ",") {
                    this.next();
                    args.push(this.expr());
                }
            }
            this.expect(")");
            const fn = FUNCTIONS[name] || MULTI_ARG[name];
            if (!fn)
                throw new Error("unknown function " + name);
            if (MULTI_ARG[name] && args.length < 2)
                throw new Error(name + " needs two arguments");
            return fn.apply(null, args);
        }
        if (name in CONSTANTS)
            return CONSTANTS[name];
        throw new Error("unknown name " + name);
    }
    throw new Error("unexpected token");
};

// Returns {ok, value, display} for a complete expression, or {ok: false} for
// anything that is not one. A bare number is not an expression: typing "42" in
// the launcher should find the app, not echo 42 back.
function evaluate(text) {
    const source = String(text ?? "").trim();
    if (source.length === 0)
        return {
            "ok": false
        };
    const tokens = tokenize(source);
    if (!tokens || tokens.length === 0)
        return {
            "ok": false
        };
    // A single number is not a calculation.
    if (tokens.length === 1 && tokens[0].type === "number")
        return {
            "ok": false
        };
    // Something has to be an operator or a call, or this is just a word.
    const hasOperator = tokens.some(t => t.type === "op" && t.value !== "(" && t.value !== ")");
    const hasCall = tokens.some((t, i) => t.type === "ident" && tokens[i + 1] && tokens[i + 1].type === "op" && tokens[i + 1].value === "(");
    if (!hasOperator && !hasCall)
        return {
            "ok": false
        };
    const parser = new Parser(tokens);
    let value;
    try {
        value = parser.expr();
    } catch (e) {
        return {
            "ok": false
        };
    }
    if (parser.pos !== tokens.length)
        return {
            "ok": false
        };
    if (typeof value !== "number" || !isFinite(value))
        return {
            "ok": false
        };
    return {
        "ok": true,
        "value": value,
        "display": format(value)
    };
}

// Float arithmetic leaves noise behind: 0.1 + 0.2 is 0.30000000000000004. Round to
// twelve significant digits, which is more than any display shows and enough to
// clear the noise, then drop the trailing zeros.
function format(value) {
    if (!isFinite(value))
        return "";
    if (Number.isInteger(value) && Math.abs(value) < 1e15)
        return String(value);
    const rounded = Number(value.toPrecision(12));
    if (Number.isInteger(rounded) && Math.abs(rounded) < 1e15)
        return String(rounded);
    return String(rounded);
}
