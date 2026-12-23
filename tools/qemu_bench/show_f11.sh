#!/usr/bin/env bash
cd /home/zero89/gbos-usb
tr -d '\033' < f11-virtcore-serial.log | sed 's/\[[0-9;]*[A-Za-z]//g' | awk '/partitions PRIMA/,/moduli caricati/' | head -40
