#!/bin/bash
cd "$(dirname "$0")" && swiftc -O judge.swift -o judge && ./judge .
