#!/usr/bin/env python3
"""Regression tests for untrusted touch-control layout expressions and objects."""
from pathlib import Path

button_source = Path("Natives/customcontrols/ControlButton.m").read_text(encoding="utf-8")
layout_source = Path("Natives/customcontrols/CustomControlsUtils.m").read_text(encoding="utf-8")
control_layout_source = Path("Natives/customcontrols/ControlLayout.m").read_text(encoding="utf-8")
controller_source = Path("Natives/CustomControlsViewController.m").read_text(encoding="utf-8")
controller_input_source = Path("Natives/input/ControllerInput.m").read_text(encoding="utf-8")


def function_body(source: str, signature: str) -> str:
    start = source.index(signature)
    opening = source.index("{", start)
    depth = 0
    state = "code"
    index = opening
    while index < len(source):
        char = source[index]
        next_char = source[index + 1] if index + 1 < len(source) else ""
        if state == "code":
            if char == '"':
                state = "string"
            elif char == "'":
                state = "char"
            elif char == "/" and next_char == "/":
                state = "line_comment"
                index += 1
            elif char == "/" and next_char == "*":
                state = "block_comment"
                index += 1
            elif char == "{":
                depth += 1
            elif char == "}":
                depth -= 1
                if depth == 0:
                    return source[opening + 1:index]
        elif state in ("string", "char"):
            if char == "\\":
                index += 1
            elif (state == "string" and char == '"') or (state == "char" and char == "'"):
                state = "code"
        elif state == "line_comment":
            if char == "\n":
                state = "code"
        elif state == "block_comment":
            if char == "*" and next_char == "/":
                state = "code"
                index += 1
        index += 1
    raise AssertionError(f"Unclosed function body: {signature}")


def expression_is_safe(value: str) -> bool:
    if not value or len(value) > 4096:
        return False
    index = 0
    while index < len(value):
        char = value[index]
        if char.isalpha():
            if value[index:index + 2] != "pi":
                return False
            before_ok = index == 0 or not (value[index - 1].isalpha() or value[index - 1] == "_")
            after_index = index + 2
            after_ok = after_index == len(value) or not (
                value[after_index].isalpha() or value[after_index] == "_"
            )
            if not before_ok or not after_ok:
                return False
            index += 2
            continue
        if char not in "0123456789.+-*/() \t\r\n":
            return False
        index += 1
    return True


for expression in (
    "0.94878495 * 1234.5 - 69.6",
    "0.5 * (1200 + 200) / 2",
    "pi * 2",
):
    assert expression_is_safe(expression), expression

placeholder = "$" + "{screen_width}"
for expression in (
    'FUNCTION(NSObject, "new")',
    'SUBQUERY([1,2], $x, $x > 0)',
    '@"not math"',
    "1 + " + placeholder,
    "1; system(1)",
    "pipi * 3",
    "x + 4",
    "1" * 4097,
):
    assert not expression_is_safe(expression), expression

helper_start = button_source.index("static BOOL ZLIsSafeControlPositionExpression")
helper = function_body(button_source, "static BOOL ZLIsSafeControlPositionExpression")
calculate = function_body(button_source, "- (CGFloat)calculateDynamicPos:(NSString *)string")
assert helper_start >= 0
assert "4096" in helper
assert "allowed.invertedSet" in helper or "characterIsMember" in helper
assert "ZLIsSafeControlPositionExpression(string)" in calculate
assert calculate.index("ZLIsSafeControlPositionExpression(string)") < calculate.index(
    "NSExpression expressionWithFormat:string"
)
assert "@try" in calculate and "@catch" in calculate
assert "isfinite" in calculate

validation = function_body(layout_source, "BOOL convertLayoutIfNecessary(NSMutableDictionary* dict)")
assert "ZLIsValidControlLayoutStructure(dict)" in validation
assert validation.index("ZLIsValidControlLayoutStructure(dict)") < validation.index("switch (version)")
assert "@try" in validation and "@catch" in validation
assert 'dict[@"scaledAt"] = @(100);' in validation

preprocess = function_body(button_source, "- (void)preProcessProperties")
assert "currentScale <= 0" in preprocess
assert "savedScale <= 0" in preprocess

load_file = function_body(control_layout_source, "- (BOOL)loadControlFile:(NSString *)name")
assert load_file.index("parseJSONFromFile") < load_file.index("convertLayoutIfNecessary") 
assert load_file.index("convertLayoutIfNecessary") < load_file.index("[self removeAllButtons]")
assert "BOOL" in control_layout_source[control_layout_source.index("- (BOOL)loadControlFile:"):control_layout_source.index("- (void)removeAllButtons")]
assert 'if ([self loadControlFile:fileName])' in controller_source
assert "if (![self.ctrlView loadControlFile:file]) return NO;" in controller_source
assert "if (![self loadControlFile:fileName]) return;" in controller_source
assert "- (BOOL)loadControlFile:(NSString *)file;" in controller_source
assert 'if ([self loadControlFile:fileName])' in controller_source
assert "lastPathComponent" in load_file
assert "NSErrorObject" in load_file

load = function_body(layout_source, "void loadControlObject(UIView* targetView, NSMutableDictionary* controlDictionary)")
assert "ControlDrawer *drawer = nil;" in load
assert "if (!drawer) continue;" in load
assert load.index("if (!drawer) continue;") < load.index("[targetView addSubview:drawer]")
assert "@try" in load and "@catch" in load

controller_tick = function_body(controller_input_source, "+ (void)tick")
idle_guard = "if (lastXValue == 0 && lastYValue == 0)"
assert idle_guard in controller_tick
assert controller_tick.index(idle_guard) < controller_tick.index("CACurrentMediaTime()")
assert "lastFrameTime = 0;" in controller_tick
assert "if (lastXValue != 0 || lastYValue != 0)" not in controller_tick
assert "CGFloat acceleration = pow(" in controller_tick
assert "lastFrameTime != 0 && (lastXValue != 0 || lastYValue != 0)" not in controller_tick
assert "CGFloat deltaTimeScale = lastFrameTime != 0" in controller_tick
assert ": 1.0;" in controller_tick
assert controller_tick.index("CGFloat deltaTimeScale") < controller_tick.index("[vc sendTouchPoint:")

print("control layout and idle-controller performance checks passed")
