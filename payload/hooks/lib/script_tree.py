#!/usr/bin/env python3
import sys

sys.dont_write_bytecode = True

import ast
import bisect
import re

TOKEN = re.compile(r"""(?P<blank>\s+|//[^\n]*|/\*.*?\*/)
|(?P<text>"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*')
|(?P<number>\d[\w.]*)
|(?P<name>[#@]?[A-Za-z_$][\w$]*)
|(?P<sign>=>|\?\.(?!\d)|\.\.\.|\?\?=?|\|\|=?|&&=?|[=!]==?|[<>]=|\+\+|--|[-+*/%]=|.)""", re.X | re.S)
REGEX = re.compile(r"/(?:\\.|\[(?:\\.|[^\]\\\n])*\]|[^/\\\[\n])+/[a-z]*")
ESCAPED = re.compile(r"\\(.)", re.S)
BEFORE_A_REGEX = {"return", "typeof", "case", "in", "of", "delete", "void", "await", "yield", "else", "do"}
MODIFIERS = {"export", "default", "async", "static", "public", "private", "protected", "readonly", "override", "abstract",
             "declare", "get", "set", "else", "do", "try", "finally", "throw", "case"}
TAKES_PARENS = {"if", "while", "switch", "with", "catch"}
PREFIXES = {"await", "new", "typeof", "void", "delete", "yield"}
TYPE_PREFIXES = {"readonly", "keyof", "typeof", "infer", "unique", "asserts", "new"}
CLOSES = {"(": ")", "[": "]", "{": "}"}
ASSIGNS = {"=", "??=", "||="}
SUMS = {"+", "-", "*", "/", "%"}
COMPARES = {"<", ">", "<=", ">=", "==", "===", "!=", "!==", "&", "|", "^"}
EACH = {"map", "flatMap", "forEach", "filter", "find", "some", "every", "reduce"}
OF_OBJECT = {"entries": "items", "values": "values", "keys": "keys"}


def unescaped(text):
    return ESCAPED.sub(lambda found: "\n" if found.group(1) == "n" else found.group(1), text)


def tokens(text, at=0, nested=False):
    out, depth = [], 0
    while at < len(text):
        if text[at] == "`":
            parts, end = template(text, at + 1)
            out.append(("template", parts, at))
            at = end
            continue
        last = out[-1] if out else ("sign", "(", 0)
        if text[at] == "/" and text[at + 1:at + 2] not in ("/", "*") and (
                last[0] == "sign" and last[1] not in (")", "]", "}") or last[0] == "name" and last[1] in BEFORE_A_REGEX):
            found = REGEX.match(text, at)
            if found:
                out.append(("number", found.group(0), at))
                at = found.end()
                continue
        found = TOKEN.match(text, at)
        kind, value = found.lastgroup, found.group(0)
        if nested and kind == "sign":
            if value == "}" and not depth:
                return out, found.end()
            depth += (value == "{") - (value == "}")
        if kind != "blank":
            out.append((kind, unescaped(value[1:-1]) if kind == "text" else value, at))
        at = found.end()
    return out, at


def template(text, at):
    parts, start = [], at
    while at < len(text) and text[at] != "`":
        if text[at] == "\\":
            at += 2
        elif text.startswith("${", at):
            parts.append(unescaped(text[start:at]))
            inside, at = tokens(text, at + 2, nested=True)
            parts.append(inside)
            start = at
        else:
            at += 1
    parts.append(unescaped(text[start:at]))
    return parts, at + 1


class Tree:
    def __init__(self, text):
        self.breaks = [found.start() for found in re.finditer("\n", text)]
        self.nodes, self.returns, self.other_names, self.in_class = [], [], {}, False
        self.tokens, self.i = tokens(text)[0], 0
        self.statements(whole=True)

    def keep(self, node, at=None):
        at = self.tokens[min(self.i, len(self.tokens) - 1)][2] if at is None else at
        node.lineno = bisect.bisect_left(self.breaks, at) + 1
        self.nodes.append(node)
        return node

    def peek(self, ahead=0):
        i = self.i + ahead
        return self.tokens[i][:2] if i < len(self.tokens) else ("end", "")

    def at_sign(self, *signs):
        kind, value = self.peek()
        return kind == "sign" and value in signs

    def at_name(self, *names):
        kind, value = self.peek()
        return kind == "name" and (not names or value in names)

    def past(self, *signs):
        if self.at_sign(*signs):
            self.i += 1
            return True
        return False

    def past_name(self, *names):
        if self.at_name(*names):
            self.i += 1
            return True
        return False

    def until(self, close):
        while self.i < len(self.tokens) and not self.past(close):
            before = self.i
            yield
            self.past(",", ";")
            if self.i == before:
                self.i += 1

    def balanced(self):
        depth = 0
        while self.i < len(self.tokens):
            kind, value = self.peek()
            self.i += 1
            if kind == "sign":
                depth += (value in CLOSES) - (value in CLOSES.values())
                if depth <= 0:
                    return

    def angles(self):
        start, depth = self.i, 0
        while self.i < len(self.tokens):
            kind, value = self.peek()
            if kind == "sign" and value in ("(", ")", ";", "=", "&&", "||"):
                break
            self.i += 1
            depth += (kind == "sign" and value == "<") - (kind == "sign" and value == ">")
            if not depth:
                return True
        self.i = start
        return False

    def past_type(self):
        self.past("|", "&")
        while True:
            while self.past_name(*TYPE_PREFIXES):
                pass
            if self.at_sign("(", "[", "{"):
                self.balanced()
                if self.past("=>"):
                    continue
            elif self.peek()[0] in ("name", "text", "number", "template"):
                self.i += 1
            else:
                return
            while self.at_sign(".", "[", "<") or self.at_name("is", "extends"):
                if self.at_sign("["):
                    self.balanced()
                elif self.at_sign("<"):
                    if not self.angles():
                        return
                else:
                    self.i += 2
            if not self.past("|", "&"):
                return

    def statements(self, whole=False):
        while self.i < len(self.tokens):
            if self.past("}"):
                if whole:
                    continue
                return
            before = self.i
            self.statement()
            if self.i == before:
                self.i += 1

    def statement(self):
        kind, word = self.peek()
        following = self.peek(1)
        if kind == "sign" and word == "{":
            self.i += 1
            return self.statements()
        if kind == "name":
            if word in ("const", "let", "var"):
                self.i += 1
                return self.declarations()
            if word in ("interface", "enum") and following[0] == "name":
                while self.i < len(self.tokens) and not self.at_sign("{"):
                    self.i += 1
                return self.balanced()
            if word == "type" and following[0] == "name":
                self.i += 2
                if self.at_sign("<"):
                    self.angles()
                if self.past("="):
                    self.past_type()
                return None
            if word == "class":
                return self.a_class()
            if word == "import" and following != ("sign", "("):
                return self.imports()
            if word in MODIFIERS and following != ("sign", "(") and following != ("sign", "="):
                self.i += 1
                return None
            if word == "return":
                self.i += 1
                value = None if self.at_sign(";", "}") else self.expression()
                if value is not None and self.returns:
                    self.returns[-1].append(ast.Return(value=value))
                return None
            if word in TAKES_PARENS and following == ("sign", "("):
                self.i += 2
                for _ in self.until(")"):
                    self.expression()
                return None
            if word == "for":
                return self.a_loop()
        value = self.expression()
        if isinstance(value, ast.Name) and self.past(":"):
            self.past_type()
        elif self.in_class and isinstance(value, ast.Call) and self.at_sign("{", ":"):
            return self.a_method(value)
        if self.at_sign(*ASSIGNS):
            self.i += 1
            self.assigned(value, self.expression())
        elif self.past("+="):
            end = self.expression()
            if value is not None and end is not None:
                self.keep(ast.AugAssign(target=value, op=ast.Add(), value=end))
        return None

    def assigned(self, target, value):
        if target is None or value is None:
            return
        if isinstance(value, ast.FunctionDef) and isinstance(target, ast.Name):
            value.name = target.id
        self.keep(ast.Assign(targets=[target], value=value))

    def declarations(self):
        while True:
            target = self.pattern()
            self.past("!")
            if self.past(":"):
                self.past_type()
            if self.past("="):
                self.assigned(target, self.expression())
            if not self.past(","):
                return

    def pattern(self):
        if self.past("["):
            return ast.Tuple(elts=[self.pattern() for _ in self.until("]")])
        if self.past("{"):
            for _ in self.until("}"):
                target = self.pattern()
                if self.past(":"):
                    target = self.pattern()
                if self.past("="):
                    self.assigned(target, self.expression())
            return ast.Tuple(elts=[])
        self.past("...")
        if self.at_name():
            self.i += 1
            return ast.Name(id=self.tokens[self.i - 1][1])
        return ast.Tuple(elts=[])

    def a_loop(self):
        self.i += 1
        self.past_name("await")
        if not self.past("("):
            return
        if self.past_name("const", "let", "var"):
            target = self.pattern()
            if self.past_name("of", "in"):
                over = self.expression()
                if over is not None:
                    self.keep(ast.For(target=target, iter=over, body=[], orelse=[]))
            elif self.past("="):
                self.assigned(target, self.expression())
        for _ in self.until(")"):
            self.expression()

    def imports(self):
        self.i += 1
        while self.i < len(self.tokens) and self.peek()[0] != "text" and not self.at_sign(";"):
            if self.at_name("as") and self.peek(1)[0] == "name" and self.tokens[self.i - 1][0] == "name":
                self.other_names[self.peek(1)[1]] = self.tokens[self.i - 1][1]
            self.i += 1
        if self.peek()[0] == "text":
            self.keep(ast.Constant(value=self.peek()[1]))
            self.i += 1

    def a_class(self):
        self.i += 1
        if self.at_name() and not self.at_name("extends"):
            self.i += 1
        while self.i < len(self.tokens) and not self.past("{"):
            self.i += 1
        outside, self.in_class = self.in_class, True
        self.statements()
        self.in_class = outside

    def a_function(self, name, places, start):
        self.returns.append([])
        outside, self.in_class = self.in_class, False
        if self.past("{"):
            self.statements()
        else:
            value = self.expression()
            if value is not None:
                self.returns[-1].append(ast.Return(value=value))
        self.in_class = outside
        arguments = ast.arguments(posonlyargs=[], args=[ast.arg(arg=getattr(p, "id", "")) for p in places], vararg=None,
                                  kwonlyargs=[], kw_defaults=[], kwarg=None, defaults=[])
        made = ast.FunctionDef(name=name, args=arguments, body=self.returns.pop(), decorator_list=[], returns=None)
        made.places = places
        return self.keep(made, start)

    def places(self):
        out = []
        for _ in self.until(")"):
            while self.at_name("public", "private", "protected", "readonly") and self.peek(1)[0] == "name":
                self.i += 1
            target = self.pattern()
            self.past("?")
            if self.past(":"):
                self.past_type()
            if self.past("="):
                self.assigned(target, self.expression())
            out.append(target)
        return out

    def a_method(self, call):
        start = self.i
        if self.past(":"):
            self.past_type()
        if not self.at_sign("{"):
            self.i = start + 1
            return
        self.a_function(getattr(call.func, "id", ""), [a for a in call.args if isinstance(a, ast.Name)], self.tokens[start][2])

    def is_arrow(self):
        start = self.i
        self.balanced()
        if self.past(":"):
            self.past_type()
        found = self.at_sign("=>")
        self.i = start
        return found

    def expression(self):
        test = self.either()
        if test is None or not self.past("?"):
            return test
        body = self.expression()
        self.past(":")
        orelse = self.expression()
        return ast.IfExp(test=test, body=body or ast.Constant(value=0), orelse=orelse or ast.Constant(value=0))

    def either(self):
        values = [self.compared()]
        while values[-1] is not None and self.past("??", "||", "&&"):
            values.append(self.compared())
        values = [v for v in values if v is not None]
        return values[0] if len(values) == 1 else ast.BoolOp(op=ast.Or(), values=values) if values else None

    def compared(self):
        left = self.sum()
        while left is not None:
            if self.past_name("as", "satisfies"):
                self.past_type()
            elif self.past(*COMPARES) or self.past_name("instanceof", "in"):
                self.sum()
                left = ast.Constant(value=0)
            else:
                return left
        return left

    def sum(self):
        left = self.unary()
        while left is not None and self.at_sign(*SUMS):
            added = self.at_sign("+")
            self.i += 1
            right = self.unary()
            left = self.keep(ast.BinOp(left=left, op=ast.Add(), right=right)) if added and right else ast.Constant(value=0)
        return left

    def unary(self):
        if self.past("..."):
            value = self.expression()
            return None if value is None else ast.Starred(value=value)
        if self.past("!", "-", "+", "~", "++", "--"):
            self.unary()
            return ast.Constant(value=0)
        if self.at_name(*PREFIXES):
            self.i += 1
            return self.unary()
        return self.after(self.primary())

    def primary(self):
        kind, value = self.peek()
        start = self.tokens[self.i][2] if self.i < len(self.tokens) else 0
        if kind == "text":
            self.i += 1
            return self.keep(ast.Constant(value=value), start)
        if kind == "number":
            self.i += 1
            return ast.Constant(value=0)
        if kind == "template":
            self.i += 1
            return self.written(value, start)
        if kind == "sign":
            if value == "(":
                if self.is_arrow():
                    self.i += 1
                    return self.arrow(self.places(), start)
                self.i += 1
                last = None
                for _ in self.until(")"):
                    last = self.expression() or last
                return last or ast.Constant(value=0)
            if value == "[":
                self.i += 1
                return ast.List(elts=[v for v in [self.expression() for _ in self.until("]")] if v is not None])
            if value == "{":
                self.i += 1
                return self.an_object()
        if kind != "name":
            return None
        self.i += 1
        if value == "async" and (self.at_name() or self.at_sign("(") and self.is_arrow()):
            return self.primary()
        if value == "function":
            self.past("*")
            name = self.peek()[1] if self.at_name() else ""
            self.past_name()
            if self.at_sign("<"):
                self.angles()
            places = self.places() if self.past("(") else []
            if self.past(":"):
                self.past_type()
            return self.a_function(name, places, start)
        if value == "class":
            self.i -= 1
            self.a_class()
            return ast.Constant(value=0)
        if self.at_sign("=>"):
            return self.arrow([ast.Name(id=value)], start)
        return ast.Name(id=value)

    def arrow(self, places, start):
        if self.past(":"):
            self.past_type()
        self.past("=>")
        return self.a_function("", places, start)

    def written(self, parts, start):
        values = []
        for part in parts:
            if isinstance(part, str):
                values.append(ast.Constant(value=part))
                continue
            outside = self.tokens, self.i
            self.tokens, self.i = part, 0
            inside = self.expression() if part else None
            self.tokens, self.i = outside
            values.append(ast.FormattedValue(value=inside or ast.Constant(value=0), conversion=-1, format_spec=None))
        return self.keep(ast.JoinedStr(values=values), start)

    def an_object(self):
        keys, values = [], []
        for _ in self.until("}"):
            while self.at_name("async", "get", "set") and self.peek(1)[0] in ("name", "text"):
                self.i += 1
            kind, word = self.peek()
            start = self.tokens[self.i][2] if self.i < len(self.tokens) else 0
            if self.past("..."):
                self.expression()
                continue
            if self.past("["):
                for _ in self.until("]"):
                    self.expression()
                key = None
            elif kind in ("name", "text", "number"):
                self.i += 1
                key = ast.Constant(value=word)
            else:
                continue
            if self.past(":"):
                value = self.expression()
            elif self.past("("):
                places = self.places()
                if self.past(":"):
                    self.past_type()
                value = self.a_function(word if isinstance(word, str) else "", places, start)
            else:
                value = ast.Name(id=word) if kind == "name" else None
            if key is not None and value is not None:
                keys.append(key)
                values.append(value)
        return ast.Dict(keys=keys, values=values)

    def after(self, value):
        while value is not None:
            start = self.tokens[self.i - 1][2]
            if self.past(".", "?."):
                if self.at_name():
                    value = ast.Attribute(value=value, attr=self.peek()[1].lstrip("#"))
                    self.i += 1
                continue
            if self.past("("):
                value = self.a_call(value, [v for v in [self.given() for _ in self.until(")")] if v is not None], start)
            elif self.past("["):
                inside = [self.expression() for _ in self.until("]")]
                value = ast.Subscript(value=value, slice=inside[0] if inside and inside[0] else ast.Constant(value=0))
            elif self.peek()[0] == "template":
                parts = self.peek()[1]
                self.i += 1
                value = self.a_call(value, [self.written(parts, start)], start)
            elif self.at_sign("<") and isinstance(value, (ast.Name, ast.Attribute)) and self.type_given():
                continue
            elif not self.past("!", "++", "--"):
                return value
        return value

    def given(self):
        value = self.expression()
        if isinstance(value, ast.Name):
            if self.past(":"):
                self.past_type()
            if self.past("="):
                self.assigned(value, self.expression())
        return value

    def type_given(self):
        start = self.i
        if self.angles() and self.at_sign("("):
            return True
        self.i = start
        return False

    def a_call(self, function, given, start):
        if isinstance(function, ast.Attribute) and isinstance(function.value, ast.Name) and function.value.id == "Object" \
                and function.attr in OF_OBJECT and len(given) == 1:
            function, given = ast.Attribute(value=given[0], attr=OF_OBJECT[function.attr]), []
        call = self.keep(ast.Call(func=function, args=given, keywords=[]), start)
        if isinstance(function, ast.Attribute) and given and isinstance(given[0], ast.FunctionDef) and given[0].places:
            if function.attr in EACH:
                self.keep(ast.For(target=given[0].places[0], iter=function.value, body=[], orelse=[]))
            elif function.attr == "then":
                self.keep(ast.Assign(targets=[given[0].places[0]], value=function.value))
        return call
