# syntax=docker/dockerfile:1

ARG TARGET=grain
ARG BASE_IMAGE=cuda-12.9-toolchain:py315-ubuntu20.04

FROM ${BASE_IMAGE} AS build

WORKDIR /workspace

RUN git clone --depth 1 --branch 0.2.14 https://github.com/andersensam/grain.git /workspace/grain
WORKDIR /workspace/grain

RUN --mount=type=cache,target=/root/.cache/bazel,id=bazel-cache-grain-0.2.14-py315-ubuntu20.04-x86_64 \
    bazel clean --expunge
