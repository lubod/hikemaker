#!/usr/bin/env python3
"""Compatibility wrapper: builds the Velická dolina dataset via build_tatry_route.py."""

from build_tatry_route import main

if __name__ == "__main__":
    raise SystemExit(main(["--route", "velicka"]))
