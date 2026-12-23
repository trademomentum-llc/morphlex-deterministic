"""Stable native test identities and checks against hidden test definitions."""

import ast
import re
import unittest


def case(case_id, criterion):
    def decorate(function):
        function.case_id = case_id
        function.criterion = criterion
        return function
    return decorate


def validate_source(source, filename="<source>"):
    tree = ast.parse(source, filename=filename)
    for node in ast.walk(tree):
        if isinstance(node, (ast.ClassDef, ast.Module)):
            names = set()
            for child in node.body:
                if isinstance(child, (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef)):
                    if child.name in names:
                        raise ValueError(f"Duplicate definition: {child.name} in {filename}")
                    names.add(child.name)


def enumerate_cases(suite):
    for item in suite:
        if isinstance(item, unittest.TestSuite):
            yield from enumerate_cases(item)
        else:
            yield item


def catalog(suite):
    rows, identities, definitions = [], set(), set()
    for test in enumerate_cases(suite):
        method = getattr(test, test._testMethodName)
        identity = getattr(method, "case_id", None)
        criterion = getattr(method, "criterion", None)
        if not identity or not re.fullmatch(r"MLX-[A-Z]+-\d{3}", identity):
            raise ValueError(f"Missing or invalid case ID: {test.id()}")
        if not criterion or not re.fullmatch(r"MLX-R(?:[1-9]|1[0-9]|2[0-9]|3[0-4])", criterion):
            raise ValueError(f"Missing or invalid criterion: {test.id()}")
        if identity in identities or test.id() in definitions:
            raise ValueError(f"Duplicate case: {identity} / {test.id()}")
        identities.add(identity)
        definitions.add(test.id())
        rows.append({"id": identity, "criterion": criterion, "test": test.id()})
    if not rows:
        raise ValueError("No tests collected")
    return sorted(rows, key=lambda row: row["id"])
