# Tested HyperBlur CPU source

This directory is a snapshot of the local native library used for the experiments. The license is in ../LICENSE. For the study use hyperblur_plan_create_ex with HYPERBLUR_PRECISE at sigma 16 or higher and four interleaved byte lanes. Store one plan per concurrent worker. The plan contains reusable scratch space.

The benchmark and all the baselines are in ../../precise. That directory also contains the frozen protocol. For a single native test run, from this directory on the test Mac use

    clang++ -std=c++17 -O3 -ffp-contract=off -Iinclude src/*.cpp tests/test.cpp -o /tmp/hb-precise-test
    /tmp/hb-precise-test

The development study that led to the snapshot used other photos. Its results are excluded from the benchmark notes tables.
