"""Two independent consumers and a control that deliberately shares state."""

import pytest


@pytest.fixture
def items():
    return []


def add_entry(values):
    values.append("one")
    assert values == ["one"]


def check_empty(values):
    assert values == []


def test_write(items):
    add_entry(items)


def test_empty(items):
    check_empty(items)


def test_shared_control():
    shared = []
    add_entry(shared)
    with pytest.raises(AssertionError):
        check_empty(shared)
