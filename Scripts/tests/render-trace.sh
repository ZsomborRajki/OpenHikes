#!/usr/bin/env bash

source "$(dirname "${BASH_SOURCE[0]}")/support.sh"

# Nothing can be recorded here, but a wrong conclusion would come from
# Scripts/lib/render-trace-report.swift: a body credited to the wrong view or
# step. So --report is run against tables in the shape `xctrace export` writes
# them: every value after its first a `ref`, each part of a message its own
# element, and one generic view name cut off mid-parameter the way a long one
# is.
render_trace="$repository_root/Scripts/render-trace.sh"
trace_fixture="$work/render-trace"
mkdir -p "$trace_fixture/run/render.trace" "$trace_fixture/run/run.xcresult"

# Recording began at 1791484382.817; the steps below begin at 383, 384 and
# 386, so a body at 1.5s is the launch's and one at 3.5s is the tap's.
cat > "$trace_fixture/toc.xml" <<'XML'
<?xml version="1.0"?>
<trace-toc><run number="1"><info><summary><start-date>2026-10-08T20:33:02.817+02:00</start-date></summary></info></run></trace-toc>
XML

# The bodies are pairs of tracepoints, so the fixture holds what could pair
# them wrongly: a body of SwiftUI's inside the launch's first and begun at
# the same instant, so that its time is a `ref`, an `END`'s second half,
# another process's body across one of the app's, a tracepoint of another
# code, and a body still open when the recording stopped. One names no
# module, which is SwiftUI's way with some views of its own, and one names a
# view the table of names lacks.
cat > "$trace_fixture/kdebug.xml" <<'XML'
<?xml version="1.0"?>
<trace-query-result>
<node xpath='//trace-toc[1]/run[1]/data[1]/table[5]'><schema name="kdebug"><col><mnemonic>time</mnemonic><name>Timestamp</name></col><col><mnemonic>thread</mnemonic><name>Thread</name></col><col><mnemonic>thread-state</mnemonic><name>Thread State</name></col><col><mnemonic>class</mnemonic><name>Class</name></col><col><mnemonic>subclass</mnemonic><name>Subclass</name></col><col><mnemonic>code</mnemonic><name>Code</name></col><col><mnemonic>function</mnemonic><name>Qualifier</name></col><col><mnemonic>arg1</mnemonic><name>Argument 1</name></col><col><mnemonic>arg2</mnemonic><name>Argument 2</name></col><col><mnemonic>arg3</mnemonic><name>Argument 3</name></col></schema><row><event-time id="1" fmt="00:01.500.000">1500000000</event-time><thread id="2" fmt="Main Thread (0x1) (OpenHikes, pid: 4242)"><tid id="3" fmt="0x1">1</tid><process id="4" fmt="OpenHikes (4242)"><pid id="5" fmt="4242">4242</pid></process></thread><sentinel/><kdebug-class id="6" fmt="MISC (0x14)">20</kdebug-class><kdebug-subclass id="7" fmt="0x11">17</kdebug-subclass><kdebug-code id="8" fmt="0x5">5</kdebug-code><kdebug-func id="9" fmt="START">1</kdebug-func><kdebug-arg id="10" fmt="0xeeeeb0b5b2b2eeee">17216892719917625070</kdebug-arg><kdebug-arg id="11" fmt="0x70ac000000000101">8118864228242161921</kdebug-arg><kdebug-arg id="12" fmt="0x70ac000000000100">8118864228242161920</kdebug-arg></row>
<row><event-time ref="1"/><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="9"/><kdebug-arg ref="10"/><kdebug-arg id="13" fmt="0x70ac000000000104">8118864228242161924</kdebug-arg><kdebug-arg id="14" fmt="0x70ac000000000105">8118864228242161925</kdebug-arg></row>
<row><event-time id="15" fmt="00:01.500.500">1500500000</event-time><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func id="16" fmt="END">2</kdebug-func><kdebug-arg ref="10"/><kdebug-arg id="17" fmt="0x6a0">1696</kdebug-arg><kdebug-arg id="18" fmt="0x1">1</kdebug-arg></row>
<row><event-time ref="15"/><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="16"/><kdebug-arg id="19" fmt="0xea89ce2">245931234</kdebug-arg><kdebug-arg id="20" fmt="0x0">0</kdebug-arg><kdebug-arg ref="20"/></row>
<row><event-time id="21" fmt="00:01.501.000">1501000000</event-time><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="16"/><kdebug-arg ref="10"/><kdebug-arg ref="17"/><kdebug-arg ref="18"/></row>
<row><event-time ref="21"/><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="16"/><kdebug-arg ref="19"/><kdebug-arg ref="20"/><kdebug-arg ref="20"/></row>
<row><event-time id="22" fmt="00:01.600.000">1600000000</event-time><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="9"/><kdebug-arg ref="10"/><kdebug-arg id="23" fmt="0x70ac000000000102">8118864228242161922</kdebug-arg><kdebug-arg ref="12"/></row>
<row><event-time id="24" fmt="00:01.600.300">1600300000</event-time><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code id="25" fmt="0x9">9</kdebug-code><kdebug-func ref="9"/><kdebug-arg ref="10"/><kdebug-arg ref="20"/><kdebug-arg ref="20"/></row>
<row><event-time id="26" fmt="00:01.600.400">1600400000</event-time><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="25"/><kdebug-func ref="16"/><kdebug-arg ref="10"/><kdebug-arg ref="20"/><kdebug-arg ref="20"/></row>
<row><event-time id="27" fmt="00:01.601.000">1601000000</event-time><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="16"/><kdebug-arg ref="10"/><kdebug-arg ref="17"/><kdebug-arg ref="18"/></row>
<row><event-time ref="27"/><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="16"/><kdebug-arg ref="19"/><kdebug-arg ref="20"/><kdebug-arg ref="20"/></row>
<row><event-time id="28" fmt="00:01.700.000">1700000000</event-time><thread id="48" fmt="Main Thread (0x7)"><tid id="49" fmt="0x7">7</tid></thread><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="9"/><kdebug-arg ref="10"/><kdebug-arg id="29" fmt="0x70ac000000000103">8118864228242161923</kdebug-arg><kdebug-arg ref="12"/></row>
<row><event-time id="30" fmt="00:01.701.000">1701000000</event-time><thread ref="48"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="16"/><kdebug-arg ref="10"/><kdebug-arg ref="17"/><kdebug-arg ref="18"/></row>
<row><event-time ref="30"/><thread ref="48"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="16"/><kdebug-arg ref="19"/><kdebug-arg ref="20"/><kdebug-arg ref="20"/></row>
<row><event-time id="31" fmt="00:01.750.000">1750000000</event-time><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="9"/><kdebug-arg ref="10"/><kdebug-arg id="32" fmt="0x70ac000000000106">8118864228242161926</kdebug-arg><kdebug-arg ref="20"/></row>
<row><event-time id="33" fmt="00:01.751.000">1751000000</event-time><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="16"/><kdebug-arg ref="10"/><kdebug-arg ref="17"/><kdebug-arg ref="18"/></row>
<row><event-time ref="33"/><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="16"/><kdebug-arg ref="19"/><kdebug-arg ref="20"/><kdebug-arg ref="20"/></row>
<row><event-time id="34" fmt="00:01.800.000">1800000000</event-time><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="9"/><kdebug-arg ref="10"/><kdebug-arg id="35" fmt="0x70ac000000000199">8118864228242162073</kdebug-arg><kdebug-arg ref="12"/></row>
<row><event-time id="36" fmt="00:01.801.000">1801000000</event-time><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="16"/><kdebug-arg ref="10"/><kdebug-arg ref="17"/><kdebug-arg ref="18"/></row>
<row><event-time ref="36"/><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="16"/><kdebug-arg ref="19"/><kdebug-arg ref="20"/><kdebug-arg ref="20"/></row>
<row><event-time id="37" fmt="00:03.500.000">3500000000</event-time><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="9"/><kdebug-arg ref="10"/><kdebug-arg ref="23"/><kdebug-arg ref="12"/></row>
<row><event-time id="38" fmt="00:03.501.000">3501000000</event-time><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="16"/><kdebug-arg ref="10"/><kdebug-arg ref="17"/><kdebug-arg ref="18"/></row>
<row><event-time ref="38"/><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="16"/><kdebug-arg ref="19"/><kdebug-arg ref="20"/><kdebug-arg ref="20"/></row>
<row><event-time id="39" fmt="00:03.600.000">3600000000</event-time><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="9"/><kdebug-arg ref="10"/><kdebug-arg ref="23"/><kdebug-arg ref="12"/></row>
<row><event-time id="40" fmt="00:03.600.500">3600500000</event-time><thread id="41" fmt="Main Thread (0x9) (OpenHikes, pid: 5151)"><tid id="42" fmt="0x9">9</tid><process id="43" fmt="OpenHikes (5151)"><pid id="44" fmt="5151">5151</pid></process></thread><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="9"/><kdebug-arg ref="10"/><kdebug-arg ref="23"/><kdebug-arg ref="12"/></row>
<row><event-time id="45" fmt="00:03.601.000">3601000000</event-time><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="16"/><kdebug-arg ref="10"/><kdebug-arg ref="17"/><kdebug-arg ref="18"/></row>
<row><event-time ref="45"/><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="16"/><kdebug-arg ref="19"/><kdebug-arg ref="20"/><kdebug-arg ref="20"/></row>
<row><event-time id="46" fmt="00:03.601.500">3601500000</event-time><thread ref="41"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="16"/><kdebug-arg ref="10"/><kdebug-arg ref="17"/><kdebug-arg ref="18"/></row>
<row><event-time ref="46"/><thread ref="41"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="16"/><kdebug-arg ref="19"/><kdebug-arg ref="20"/><kdebug-arg ref="20"/></row>
<row><event-time id="47" fmt="00:03.800.000">3800000000</event-time><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="9"/><kdebug-arg ref="10"/><kdebug-arg ref="11"/><kdebug-arg ref="12"/></row>
<row><event-time id="50" fmt="00:03.801.000">3801000000</event-time><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="16"/><kdebug-arg ref="10"/><kdebug-arg ref="17"/><kdebug-arg ref="18"/></row>
<row><event-time ref="50"/><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="16"/><kdebug-arg ref="19"/><kdebug-arg ref="20"/><kdebug-arg ref="20"/></row>
<row><event-time id="51" fmt="00:03.900.000">3900000000</event-time><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="9"/><kdebug-arg ref="10"/><kdebug-arg ref="23"/><kdebug-arg ref="12"/></row>
</node></trace-query-result>
XML

# Each name is given just before it is used and taken away just after.
cat > "$trace_fixture/kdebug-strings.xml" <<'XML'
<?xml version="1.0"?>
<trace-query-result>
<node xpath='//trace-toc[1]/run[1]/data[1]/table[2]'><schema name="kdebug-strings"><col><mnemonic>time</mnemonic><name>Timestamp</name></col><col><mnemonic>raw-string</mnemonic><name>Raw String</name></col><col><mnemonic>raw-string-id</mnemonic><name>Raw String ID</name></col></schema><row><event-time id="1" fmt="00:01.499.000">1499000000</event-time><raw-string id="2" fmt="OpenHikes.debug.dylib">OpenHikes.debug.dylib</raw-string><kdebug-string id="3" fmt="0x70ac000000000100">8118864228242161920</kdebug-string></row>
<row><event-time id="4" fmt="00:01.499.000">1499000500</event-time><raw-string id="5" fmt=""></raw-string><kdebug-string ref="3"/></row>
<row><event-time id="6" fmt="00:01.499.001">1499001000</event-time><raw-string id="7" fmt="OpenHikesView">OpenHikesView</raw-string><kdebug-string id="8" fmt="0x70ac000000000101">8118864228242161921</kdebug-string></row>
<row><event-time id="9" fmt="00:01.499.001">1499001500</event-time><raw-string ref="5"/><kdebug-string ref="8"/></row>
<row><event-time id="10" fmt="00:01.499.002">1499002000</event-time><raw-string id="11" fmt="MapScreenAlerts">MapScreenAlerts</raw-string><kdebug-string id="12" fmt="0x70ac000000000102">8118864228242161922</kdebug-string></row>
<row><event-time id="13" fmt="00:01.499.002">1499002500</event-time><raw-string ref="5"/><kdebug-string ref="12"/></row>
<row><event-time id="14" fmt="00:01.499.003">1499003000</event-time><raw-string id="15" fmt="GlassStack&lt;HStack&lt;TupleContent&lt;Pack{Image, Text">GlassStack&lt;HStack&lt;TupleContent&lt;Pack{Image, Text</raw-string><kdebug-string id="16" fmt="0x70ac000000000103">8118864228242161923</kdebug-string></row>
<row><event-time id="17" fmt="00:01.499.003">1499003500</event-time><raw-string ref="5"/><kdebug-string ref="16"/></row>
<row><event-time id="18" fmt="00:01.499.004">1499004000</event-time><raw-string id="19" fmt="MainMenuItemHost.RootView">MainMenuItemHost.RootView</raw-string><kdebug-string id="20" fmt="0x70ac000000000104">8118864228242161924</kdebug-string></row>
<row><event-time id="21" fmt="00:01.499.004">1499004500</event-time><raw-string ref="5"/><kdebug-string ref="20"/></row>
<row><event-time id="22" fmt="00:01.499.005">1499005000</event-time><raw-string id="23" fmt="SwiftUI">SwiftUI</raw-string><kdebug-string id="24" fmt="0x70ac000000000105">8118864228242161925</kdebug-string></row>
<row><event-time id="25" fmt="00:01.499.005">1499005500</event-time><raw-string ref="5"/><kdebug-string ref="24"/></row>
<row><event-time id="26" fmt="00:01.499.006">1499006000</event-time><raw-string id="27" fmt="Color">Color</raw-string><kdebug-string id="28" fmt="0x70ac000000000106">8118864228242161926</kdebug-string></row>
<row><event-time id="29" fmt="00:01.499.006">1499006500</event-time><raw-string ref="5"/><kdebug-string ref="28"/></row>
</node></trace-query-result>
XML

# An update names its property by address, so the fixture holds what could
# give one the wrong view or the wrong value before it: an address nothing was
# attached at, the same address in two processes, and one let go and attached
# again elsewhere, whose next value is a first one. The last message is in no
# form the report knows.
cat > "$trace_fixture/os-signpost.xml" <<'XML'
<?xml version="1.0"?>
<trace-query-result>
<node xpath='//trace-toc[1]/run[1]/data[1]/table[1]'><schema name="os-signpost"><col><mnemonic>time</mnemonic><name>Timestamp</name></col><col><mnemonic>thread</mnemonic><name>Thread</name></col><col><mnemonic>process</mnemonic><name>Process</name></col><col><mnemonic>event-type</mnemonic><name>Event Type</name></col><col><mnemonic>name</mnemonic><name>Name</name></col><col><mnemonic>message</mnemonic><name>Message</name></col></schema><row><event-time id="1" fmt="00:01.200.000">1200000000</event-time><thread id="2" fmt="Main Thread (0x1) (OpenHikes, pid: 4242)"><tid id="3" fmt="0x1">1</tid><process id="4" fmt="OpenHikes (4242)"><pid id="5" fmt="4242">4242</pid></process></thread><process ref="4"/><event-type id="6" fmt="Event">Event</event-type><signpost-name id="7" fmt="LinkUpdate">LinkUpdate</signpost-name><os-log-metadata id="8" fmt="Updated: Environment&lt;ScenePhase&gt; [ 0x50 ] - inactive"><narrative-text id="9" fmt="Updated: ">Updated: </narrative-text><string id="10" fmt="Environment&lt;ScenePhase&gt; [ 0x50 ] - inactive">Environment&lt;ScenePhase&gt; [ 0x50 ] - inactive</string></os-log-metadata></row>
<row><event-time id="11" fmt="00:01.300.000">1300000000</event-time><thread ref="2"/><process ref="4"/><event-type ref="6"/><signpost-name id="12" fmt="LinkCreate">LinkCreate</signpost-name><os-log-metadata id="13" fmt="Attached: State&lt;Bool&gt; [ 0x100 ] to OpenHikesView (in OpenHikes.debug.dylib) at offset +16 [10 513] (0x6)"><narrative-text id="14" fmt="Attached: ">Attached: </narrative-text><string id="15" fmt="State&lt;Bool&gt; [ 0x100 ] to OpenHikesView (in OpenHikes.debug.dylib) at offset +16 [10 513] (0x6)">State&lt;Bool&gt; [ 0x100 ] to OpenHikesView (in OpenHikes.debug.dylib) at offset +16 [10 513] (0x6)</string></os-log-metadata></row>
<row><event-time id="16" fmt="00:01.310.000">1310000000</event-time><thread ref="2"/><process ref="4"/><event-type ref="6"/><signpost-name ref="12"/><os-log-metadata id="17" fmt="Attached: Binding&lt;Bool&gt; [ 0x200 ] to MapScreenAlerts (in OpenHikes.debug.dylib) at offset +16 [10 513] (0x6)"><narrative-text ref="14"/><string id="18" fmt="Binding&lt;Bool&gt; [ 0x200 ] to MapScreenAlerts (in OpenHikes.debug.dylib) at offset +16 [10 513] (0x6)">Binding&lt;Bool&gt; [ 0x200 ] to MapScreenAlerts (in OpenHikes.debug.dylib) at offset +16 [10 513] (0x6)</string></os-log-metadata></row>
<row><event-time id="19" fmt="00:01.320.000">1320000000</event-time><thread ref="2"/><process ref="4"/><event-type ref="6"/><signpost-name ref="12"/><os-log-metadata id="20" fmt="Attached: State&lt;Optional&lt;Hike&gt;&gt; [ 0x300 ] to OpenHikesView (in OpenHikes.debug.dylib) at offset +16 [10 513] (0x6)"><narrative-text ref="14"/><string id="21" fmt="State&lt;Optional&lt;Hike&gt;&gt; [ 0x300 ] to OpenHikesView (in OpenHikes.debug.dylib) at offset +16 [10 513] (0x6)">State&lt;Optional&lt;Hike&gt;&gt; [ 0x300 ] to OpenHikesView (in OpenHikes.debug.dylib) at offset +16 [10 513] (0x6)</string></os-log-metadata></row>
<row><event-time id="22" fmt="00:01.330.000">1330000000</event-time><thread id="23" fmt="Main Thread (0x9) (OpenHikes, pid: 5151)"><tid id="24" fmt="0x9">9</tid><process id="25" fmt="OpenHikes (5151)"><pid id="26" fmt="5151">5151</pid></process></thread><process ref="25"/><event-type ref="6"/><signpost-name ref="12"/><os-log-metadata ref="17"/></row>
<row><event-time id="27" fmt="00:01.400.000">1400000000</event-time><thread ref="2"/><process ref="4"/><event-type ref="6"/><signpost-name ref="7"/><os-log-metadata id="28" fmt="Updated: State&lt;Bool&gt; [ 0x100 ] - false"><narrative-text ref="9"/><string id="29" fmt="State&lt;Bool&gt; [ 0x100 ] - false">State&lt;Bool&gt; [ 0x100 ] - false</string></os-log-metadata></row>
<row><event-time id="30" fmt="00:01.410.000">1410000000</event-time><thread ref="2"/><process ref="4"/><event-type ref="6"/><signpost-name ref="7"/><os-log-metadata id="31" fmt="Updated: Binding&lt;Bool&gt; [ 0x200 ] - false"><narrative-text ref="9"/><string id="32" fmt="Binding&lt;Bool&gt; [ 0x200 ] - false">Binding&lt;Bool&gt; [ 0x200 ] - false</string></os-log-metadata></row>
<row><event-time id="33" fmt="00:01.420.000">1420000000</event-time><thread ref="2"/><process ref="4"/><event-type ref="6"/><signpost-name ref="7"/><os-log-metadata id="34" fmt="Updated: State&lt;Optional&lt;Hike&gt;&gt; [ 0x300 ] - nil"><narrative-text ref="9"/><string id="35" fmt="State&lt;Optional&lt;Hike&gt;&gt; [ 0x300 ] - nil">State&lt;Optional&lt;Hike&gt;&gt; [ 0x300 ] - nil</string></os-log-metadata></row>
<row><event-time id="36" fmt="00:01.430.000">1430000000</event-time><thread ref="23"/><process ref="25"/><event-type ref="6"/><signpost-name ref="7"/><os-log-metadata ref="31"/></row>
<row><event-time id="37" fmt="00:01.440.000">1440000000</event-time><thread ref="2"/><process ref="4"/><event-type id="38" fmt="Begin">Begin</event-type><signpost-name id="39" fmt="PlatformViewUpdate">PlatformViewUpdate</signpost-name><os-log-metadata id="40" fmt="PlatformUpdate: (0x6) PlatformViewRepresentableAdaptor&lt;MapView&gt; [ 0x100 ]"><narrative-text id="41" fmt="PlatformUpdate: ">PlatformUpdate: </narrative-text><string id="42" fmt="(0x6) PlatformViewRepresentableAdaptor&lt;MapView&gt; [ 0x100 ]">(0x6) PlatformViewRepresentableAdaptor&lt;MapView&gt; [ 0x100 ]</string></os-log-metadata></row>
<row><event-time id="43" fmt="00:03.450.000">3450000000</event-time><thread ref="2"/><process ref="4"/><event-type ref="6"/><signpost-name ref="7"/><os-log-metadata ref="31"/></row>
<row><event-time id="44" fmt="00:03.550.000">3550000000</event-time><thread ref="23"/><process ref="25"/><event-type ref="6"/><signpost-name ref="7"/><os-log-metadata ref="31"/></row>
<row><event-time id="45" fmt="00:03.560.000">3560000000</event-time><thread ref="2"/><process ref="4"/><event-type ref="6"/><signpost-name id="46" fmt="LinkDestroy">LinkDestroy</signpost-name><os-log-metadata id="47" fmt="Detached: [ 0x100 ]"><narrative-text id="48" fmt="Detached: ">Detached: </narrative-text><string id="49" fmt="[ 0x100 ]">[ 0x100 ]</string></os-log-metadata></row>
<row><event-time id="50" fmt="00:03.570.000">3570000000</event-time><thread ref="2"/><process ref="4"/><event-type ref="6"/><signpost-name ref="12"/><os-log-metadata id="51" fmt="Attached: State&lt;Bool&gt; [ 0x100 ] to MapScreenAlerts (in OpenHikes.debug.dylib) at offset +16 [10 513] (0x6)"><narrative-text ref="14"/><string id="52" fmt="State&lt;Bool&gt; [ 0x100 ] to MapScreenAlerts (in OpenHikes.debug.dylib) at offset +16 [10 513] (0x6)">State&lt;Bool&gt; [ 0x100 ] to MapScreenAlerts (in OpenHikes.debug.dylib) at offset +16 [10 513] (0x6)</string></os-log-metadata></row>
<row><event-time id="53" fmt="00:03.580.000">3580000000</event-time><thread ref="2"/><process ref="4"/><event-type ref="6"/><signpost-name ref="7"/><os-log-metadata id="54" fmt="Updated: State&lt;Bool&gt; [ 0x100 ] - true"><narrative-text ref="9"/><string id="55" fmt="State&lt;Bool&gt; [ 0x100 ] - true">State&lt;Bool&gt; [ 0x100 ] - true</string></os-log-metadata></row>
<row><event-time id="56" fmt="00:03.750.000">3750000000</event-time><thread ref="2"/><process ref="4"/><event-type ref="6"/><signpost-name ref="7"/><os-log-metadata id="57" fmt="Updated: State&lt;Optional&lt;Hike&gt;&gt; [ 0x300 ] - Optional(OpenHikesData.Hike)"><narrative-text ref="9"/><string id="58" fmt="State&lt;Optional&lt;Hike&gt;&gt; [ 0x300 ] - Optional(OpenHikesData.Hike)">State&lt;Optional&lt;Hike&gt;&gt; [ 0x300 ] - Optional(OpenHikesData.Hike)</string></os-log-metadata></row>
<row><event-time id="59" fmt="00:03.850.000">3850000000</event-time><thread ref="2"/><process ref="4"/><event-type ref="6"/><signpost-name ref="7"/><os-log-metadata id="60" fmt="Changed: State&lt;Bool&gt; at 0x100"><narrative-text id="61" fmt="Changed: ">Changed: </narrative-text><string id="62" fmt="State&lt;Bool&gt; at 0x100">State&lt;Bool&gt; at 0x100</string></os-log-metadata></row>
</node></trace-query-result>
XML

cat > "$trace_fixture/tests.json" <<'JSON'
{"testNodes":[{"children":[{"children":[{"children":[{"name":"testOne()","nodeIdentifier":"OpenHikesUITests/testOne()","nodeType":"Test Case","result":"Passed","durationInSeconds":4.5}],"name":"OpenHikesUITests","nodeType":"Test Suite","result":"Passed"}],"name":"OpenHikesUITests","nodeType":"UI test bundle","result":"Passed"}],"name":"OpenHikes","nodeType":"Test Plan","result":"Passed"}]}
JSON

cat > "$trace_fixture/activities.json" <<'JSON'
{"testIdentifier":"OpenHikesUITests/testOne()","testRuns":[{"activities":[{"title":"Start Test at 2026-10-08 20:33:03.000","startTime":1791484383.0},{"title":"Open tappium.com.OpenHikes","startTime":1791484384.0,"childActivities":[{"title":"Wait for tappium.com.OpenHikes to idle","startTime":1791484384.5}]},{"title":"Tap \"Done\" Button","startTime":1791484386.0}]}]}
JSON

trace_run="$trace_fixture/run"
STUB_TRACE_DIR="$trace_fixture" \
    run_script "render-trace --report credits each body to its step and its cause" \
        "$render_trace" --report "$trace_run"
report="$(cat "$trace_run/report.md" 2>/dev/null || true)"
# The tap re-evaluated the alerts three times: twice after a binding that
# printed the same before and after, once with nothing named at all.
if expect_status 0 \
    && expect_contains "$output" "Report: $trace_run/report.md" "the output" \
    && expect_contains "$output" "| MapScreenAlerts | 4 | 4.0 |" "the summary printed" \
    && expect_contains "$report" '| 3 | MapScreenAlerts | OpenHikesUITests/testOne() | 2. Tap "Done" Button | Binding<Bool> (prints unchanged) ×2, unexplained ×1 |' "the hot spots" \
    && expect_contains "$report" "| OpenHikesView | 2 | 2.0 | State<Optional<Hike>> ×1, unexplained ×1 |" "the per-view table" \
    && expect_contains "$report" "| GlassStack<…> | 1 |" "the per-view table" \
    && expect_contains "$report" "1 body evaluation(s) named a view or a module the recording does not know and were left out." "the report" \
    && expect_contains "$report" "1 of SwiftUI's property signposts could not be read and were left out." "the report" \
    && expect_absent "$report" "could not be placed" "the report" \
    && expect_absent "$report" "left no property signposts" "the report" \
    && expect_absent "$report" "MainMenuItemHost" "the report" \
    && expect_absent "$report" "State<Bool>" "the report" \
    && expect_absent "$report" "busy on average" "the report" \
    && expect_absent "$report" "| CPU |" "the report"; then
    pass
fi

expected_tsv="test	step	view	bodies	nanoseconds	unexplained
OpenHikesUITests/testOne()	1. Open tappium.com.OpenHikes	GlassStack<…>	1	1000000	1
OpenHikesUITests/testOne()	1. Open tappium.com.OpenHikes	MapScreenAlerts	1	1000000	1
OpenHikesUITests/testOne()	1. Open tappium.com.OpenHikes	OpenHikesView	1	1000000	1
OpenHikesUITests/testOne()	2. Tap \"Done\" Button	MapScreenAlerts	3	3000000	1
OpenHikesUITests/testOne()	2. Tap \"Done\" Button	OpenHikesView	1	1000000	0"
current="render-trace --report writes one bodies.tsv row per test, step and view"
actual_tsv="$(cat "$trace_run/bodies.tsv" 2>/dev/null || true)"
if [[ "$actual_tsv" == "$expected_tsv" ]]; then
    pass
else
    fail "bodies.tsv is not what the fixture holds" "$(diff <(printf '%s\n' "$expected_tsv") <(printf '%s\n' "$actual_tsv") || true)"
fi

# The baseline is summed per test and view, so a body that moved from one
# step to another is not a change and a view that appeared is.
cat > "$trace_fixture/baseline.tsv" <<'TSV'
test	step	view	bodies	nanoseconds	unexplained
OpenHikesUITests/testOne()	1. Open tappium.com.OpenHikes	MapScreenAlerts	1	1000000	1
OpenHikesUITests/testOne()	2. Tap "Done" Button	MapScreenAlerts	1	1000000	1
OpenHikesUITests/testOne()	2. Tap "Done" Button	OpenHikesView	2	2000000	0
OpenHikesUITests/testGone()	2. Tap "Done" Button	OpenHikesView	9	9000000	0
TSV
STUB_TRACE_DIR="$trace_fixture" \
    run_script "render-trace --baseline reports each view whose count moved, and only those" \
        "$render_trace" --report "$trace_run" --baseline "$trace_fixture/baseline.tsv"
report="$(cat "$trace_run/report.md" 2>/dev/null || true)"
if expect_status 0 \
    && expect_contains "$report" "1 test(s) compared. Across the views that changed: 2 → 5 bodies." "the comparison" \
    && expect_contains "$report" "| OpenHikesUITests/testOne() | MapScreenAlerts | 2 | 4 | +2 |" "the comparison" \
    && expect_contains "$report" "| OpenHikesUITests/testOne() | GlassStack<…> | 0 | 1 | +1 |" "the comparison" \
    && expect_absent "$report" "| OpenHikesUITests/testOne() | OpenHikesView |" "the comparison" \
    && expect_absent "$report" "testGone" "the comparison"; then
    pass
fi

# SwiftUI's events are collected from every simulator on the machine, so the
# third alert body in the tap — process 5151's, which is not one of the app's
# on the recorded simulator — is another session's and must not be counted,
# and neither is the second binding update before it, which the same process
# sent. The launch's generic view is on a thread that names no process, and is
# kept and counted rather than guessed at.
filtered_run="$trace_fixture/filtered"
mkdir -p "$filtered_run/render.trace" "$filtered_run/run.xcresult"
printf '4242\n' > "$filtered_run/processes.txt"
STUB_TRACE_DIR="$trace_fixture" \
    run_script "render-trace leaves out another simulator's bodies" \
        "$render_trace" --report "$filtered_run"
report="$(cat "$filtered_run/report.md" 2>/dev/null || true)"
if expect_status 0 \
    && expect_contains "$report" "**1 bodies and 1 property updates from 1 other process(es) were left out**" "the report" \
    && expect_contains "$report" "1 event(s) could not be placed in a process and were kept." "the report" \
    && expect_contains "$report" "| MapScreenAlerts | 3 | 3.0 | Binding<Bool> (prints unchanged) ×1, unexplained ×2 |" "the per-view table" \
    && expect_contains "$report" "| OpenHikesView | 2 | 2.0 | State<Optional<Hike>> ×1, unexplained ×1 |" "the per-view table" \
    && expect_absent "$report" "| 3 | MapScreenAlerts |" "the hot spots"; then
    pass
fi

# Signposts are lost sooner than tracepoints are, and a launch without them
# reads as one whose every body ran for no reason, so the report says so.
silent_fixture="$work/render-trace-silent"
mkdir -p "$silent_fixture/run/render.trace" "$silent_fixture/run/run.xcresult"
cp "$trace_fixture"/*.xml "$trace_fixture"/*.json "$silent_fixture/"
sed -e '/^<row>/d' -e 's:</schema>.*:</schema>:' "$trace_fixture/os-signpost.xml" > "$silent_fixture/os-signpost.xml"
STUB_TRACE_DIR="$silent_fixture" \
    run_script "render-trace says which launches lost their property signposts" \
        "$render_trace" --report "$silent_fixture/run"
if expect_status 0 \
    && expect_contains "$(cat "$silent_fixture/run/report.md" 2>/dev/null || true)" \
        "**2 of the app's 2 launches left no property signposts**" "the report"; then
    pass
fi

# Two launches, and a test each: 4242 updated the alerts' binding after its last
# alert body, and 5151 drew the same view next without a signpost to its name.
# The update is 4242's alone, so 5151's body is unexplained, and the report says
# which test's causes are missing. The widget's process is one of the
# simulator's too and draws nothing of the app's, so it is no launch of the app
# even when every module is shown.
launches_fixture="$work/render-trace-launches"
launches_run="$launches_fixture/run"
mkdir -p "$launches_run/render.trace" "$launches_run/run.xcresult"
cp "$trace_fixture"/*.xml "$trace_fixture"/*.json "$launches_fixture/"
printf '4242\n5151\n6161\n' > "$launches_run/processes.txt"
sed -e '/<thread id="23"/d' -e '/<thread ref="23"/d' \
    -e 's:fmt="00\:03.450.000">3450000000<:fmt="00\:03.600.200">3600200000<:' \
    "$trace_fixture/os-signpost.xml" > "$launches_fixture/os-signpost.xml"
{
    sed '/^<\/node>/,$d' "$trace_fixture/kdebug.xml"
    widget_row='<sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/>'
    printf '%s%s%s\n' \
        '<row><event-time id="900" fmt="00:03.950.000">3950000000</event-time><thread id="901" fmt="Main Thread (0xa) (OpenWidgetExtension, pid: 6161)"/>' \
        "$widget_row" \
        '<kdebug-func ref="9"/><kdebug-arg ref="10"/><kdebug-arg id="902" fmt="0x70ac000000000106">8118864228242161926</kdebug-arg><kdebug-arg id="903" fmt="0x0">0</kdebug-arg></row>'
    printf '%s%s%s\n' \
        '<row><event-time id="904" fmt="00:03.951.000">3951000000</event-time><thread ref="901"/>' \
        "$widget_row" \
        '<kdebug-func ref="16"/><kdebug-arg ref="10"/><kdebug-arg ref="903"/><kdebug-arg ref="903"/></row>'
    echo '</node></trace-query-result>'
} > "$launches_fixture/kdebug.xml"
cat > "$launches_fixture/activities.json" <<'JSON'
{"testIdentifier":"OpenHikesUITests/testOne()","testRuns":[{"activities":[{"title":"Start Test at 2026-10-08 20:33:03.000","startTime":1791484383.0}]},{"activities":[{"title":"Start Test at 2026-10-08 20:33:06.417","startTime":1791484386.4174}]}]}
JSON
STUB_TRACE_DIR="$launches_fixture" \
    run_script "render-trace gives a body no other launch's property updates" \
        "$render_trace" --report "$launches_run"
report="$(cat "$launches_run/report.md" 2>/dev/null || true)"
if expect_status 0 \
    && expect_contains "$(cat "$launches_run/bodies.tsv" 2>/dev/null || true)" \
        "OpenHikesUITests/testOne()	0. Start Test at 2026-10-08 20:33:06.417	MapScreenAlerts	1	1000000	1" "bodies.tsv"; then
    pass
fi
current="render-trace names the test whose launch lost its property signposts"
lost_launch="**1 of the app's 2 launches left no property signposts**"
if expect_contains "$report" "$lost_launch" "the report" \
    && expect_contains "$report" ": OpenHikesUITests/testOne() (pid 5151)." "the report" \
    && expect_absent "$report" "(pid 4242)" "the report"; then
    pass
fi
STUB_TRACE_DIR="$launches_fixture" \
    run_script "render-trace --all-modules counts the app's launches and not the widget's" \
        "$render_trace" --report "$launches_run" --all-modules
report="$(cat "$launches_run/report.md" 2>/dev/null || true)"
if expect_status 0 \
    && expect_contains "$report" "$lost_launch" "the report" \
    && expect_absent "$report" "(pid 6161)" "the report"; then
    pass
fi

# A report of no bodies would read as an app that never redraws, so a
# recording with none of the app's is an error instead.
none_run="$trace_fixture/none"
mkdir -p "$none_run/render.trace" "$none_run/run.xcresult"
printf '9999\n' > "$none_run/processes.txt"
sed 's/Main Thread (0x7)/Main Thread (0x7) (OpenHikes, pid: 5151)/' "$trace_fixture/kdebug.xml" > "$work/kdebug-placed.xml"
none_fixture="$work/render-trace-none"
mkdir -p "$none_fixture"
cp "$trace_fixture"/*.xml "$trace_fixture"/*.json "$none_fixture/"
mv "$work/kdebug-placed.xml" "$none_fixture/kdebug.xml"
STUB_TRACE_DIR="$none_fixture" \
    run_script "render-trace fails on a recording with none of the app's bodies" \
        "$render_trace" --report "$none_run"
if expect_status 1 \
    && expect_contains "$output" "the recording holds 9 SwiftUI bodies and none of them is the app's" "the error" \
    && expect_absent "$output" "Report:" "the output"; then
    pass
fi

# The script writes down how busy the CPU was while it records, and the report
# averages the readings in each test's window: here 20 and 90, from the launch
# until the 4.5 seconds the test took are up. The 40 after the test is not its.
# A window that holds no reading takes the last one before it.
loaded_run="$trace_fixture/loaded"
mkdir -p "$loaded_run/render.trace" "$loaded_run/run.xcresult"
cat > "$loaded_run/cpu.txt" <<'CPU'
cores 16
1791484380 10
1791484384 20
1791484386 90
1791484390 40
CPU
STUB_TRACE_DIR="$trace_fixture" \
    run_script "render-trace says how busy the machine was during each test" \
        "$render_trace" --report "$loaded_run" --baseline "$trace_fixture/baseline.tsv"
report="$(cat "$loaded_run/report.md" 2>/dev/null || true)"
if expect_status 0 \
    && expect_contains "$report" "The machine's CPU, 16 cores, was 55% busy on average in the quietest test run and 55% in the busiest." "the report" \
    && expect_contains "$report" "### OpenHikesUITests/testOne() — Passed, 7 bodies, 7.0 ms, CPU 55% busy" "the test's heading" \
    && expect_contains "$report" '| 3 | MapScreenAlerts | OpenHikesUITests/testOne() | 2. Tap "Done" Button | Binding<Bool> (prints unchanged) ×2, unexplained ×1 | 55% |' "the hot spots" \
    && expect_contains "$report" "| OpenHikesUITests/testOne() | MapScreenAlerts | 2 | 4 | +2 | 55% |" "the comparison"; then
    pass
fi
printf 'cores 16\n1791484380 31\n' > "$loaded_run/cpu.txt"
STUB_TRACE_DIR="$trace_fixture" \
    run_script "render-trace takes the last CPU reading before a test that holds none" \
        "$render_trace" --report "$loaded_run"
report="$(cat "$loaded_run/report.md" 2>/dev/null || true)"
if expect_status 0 \
    && expect_contains "$report" "### OpenHikesUITests/testOne() — Passed, 7 bodies, 7.0 ms, CPU 31% busy" "the test's heading"; then
    pass
fi

# A retried test gives each attempt's duration on a repetition of its own. The
# first is read from 383 for 4.5 seconds and the retry from 389 for 2, so the
# 90s between them and after the last are neither's.
retried_fixture="$work/render-trace-retried"
retried_run="$retried_fixture/run"
mkdir -p "$retried_run/render.trace" "$retried_run/run.xcresult"
cp "$trace_fixture"/*.xml "$retried_fixture/"
cat > "$retried_fixture/tests.json" <<'JSON'
{"testNodes":[{"children":[{"children":[{"children":[{"name":"testOne()","nodeIdentifier":"OpenHikesUITests/testOne()","nodeType":"Test Case","result":"Passed","durationInSeconds":3.25,"children":[{"name":"First Run","nodeIdentifier":"1","nodeType":"Repetition","result":"Failed","durationInSeconds":4.5},{"name":"Retry 1","nodeIdentifier":"2","nodeType":"Repetition","result":"Passed","durationInSeconds":2.0}]}],"name":"OpenHikesUITests","nodeType":"Test Suite","result":"Passed"}],"name":"OpenHikesUITests","nodeType":"UI test bundle","result":"Passed"}],"name":"OpenHikes","nodeType":"Test Plan","result":"Passed"}]}
JSON
cat > "$retried_fixture/activities.json" <<'JSON'
{"testIdentifier":"OpenHikesUITests/testOne()","testRuns":[{"activities":[{"title":"Start Test at 2026-10-08 20:33:03.000","startTime":1791484383.0},{"title":"Open tappium.com.OpenHikes","startTime":1791484384.0},{"title":"Tap \"Done\" Button","startTime":1791484386.0}]},{"activities":[{"title":"Start Test at 2026-10-08 20:33:09.000","startTime":1791484389.0},{"title":"Open tappium.com.OpenHikes","startTime":1791484389.5}]}]}
JSON
cat > "$retried_run/cpu.txt" <<'CPU'
cores 16
1791484384 10
1791484386 10
1791484388 90
1791484390 10
1791484392 90
1791484394 90
CPU
STUB_TRACE_DIR="$retried_fixture" \
    run_script "render-trace reads each attempt's CPU over its own seconds, not those between or after" \
        "$render_trace" --report "$retried_run"
report="$(cat "$retried_run/report.md" 2>/dev/null || true)"
if expect_status 0 \
    && expect_contains "$report" "was 10% busy on average in the quietest test run and 10% in the busiest." "the report" \
    && expect_contains "$report" "### OpenHikesUITests/testOne() (attempt 1) — Passed, 7 bodies, 7.0 ms, CPU 10% busy" "the first attempt's heading" \
    && expect_contains "$report" "### OpenHikesUITests/testOne() — Passed, 0 bodies, 0.0 ms, CPU 10% busy" "the retry's heading"; then
    pass
fi

# That retry holds no body, which is a recording lost and not a view that drew
# nothing, so the report names it and leaves it out of the comparison.
STUB_TRACE_DIR="$retried_fixture" \
    run_script "render-trace compares no attempt the recording holds no body of" \
        "$render_trace" --report "$retried_run" --baseline "$trace_fixture/baseline.tsv"
report="$(cat "$retried_run/report.md" 2>/dev/null || true)"
if expect_status 0 \
    && expect_contains "$report" "**The recording holds none of the app's bodies during 1 of 2 test run(s)**" "the report" \
    && expect_contains "$report" "1 test(s) not compared, because this recording holds none of the app's bodies during them: OpenHikesUITests/testOne()." "the comparison" \
    && expect_absent "$report" "Across the views that changed" "the comparison" \
    && expect_absent "$report" "| OpenHikesUITests/testOne() | MapScreenAlerts | 2 | 0 |" "the comparison"; then
    pass
fi

# A closure SwiftUI runs for the app — a ScrollViewReader's — is counted
# against SwiftUI's own view, so the one way to see it is to keep them.
STUB_TRACE_DIR="$trace_fixture" \
    run_script "render-trace --all-modules keeps SwiftUI's own views in the report" \
        "$render_trace" --report "$trace_run" --all-modules
report="$(cat "$trace_run/report.md" 2>/dev/null || true)"
if expect_status 0 \
    && expect_contains "$report" "9 bodies of every view" "the report" \
    && expect_contains "$report" "| MainMenuItemHost.RootView | 1 | 0.5 |" "the per-view table" \
    && expect_contains "$report" "| Color | 1 |" "the per-view table"; then
    pass
fi

# A full run's per-view table is more than a pipe holds, and the summary printed
# after the report is its first lines, so a reader that left early would fail
# the writer. Four thousand views, one body each, all at launch.
wide_fixture="$work/render-trace-wide"
mkdir -p "$wide_fixture/run/render.trace" "$wide_fixture/run/run.xcresult"
cp "$trace_fixture/toc.xml" "$trace_fixture/os-signpost.xml" \
    "$trace_fixture/tests.json" "$trace_fixture/activities.json" "$wide_fixture/"
{
    # The declaration, the root and the first three tracepoints, which name
    # the thread, the two qualifiers, the signpost and the module that every
    # one after them refers to.
    sed -n '1,5p' "$trace_fixture/kdebug.xml"
    for (( view = 1; view <= 4000; view++ )); do
        printf '<row><event-time id="%d" fmt="00:01.600.000">%d</event-time><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="9"/><kdebug-arg ref="10"/><kdebug-arg id="%d" fmt="0x%x">%d</kdebug-arg><kdebug-arg ref="12"/></row>\n' \
            $(( view * 3 + 100 )) $(( 1600000000 + view * 1000 )) $(( view * 3 + 101 )) "$view" "$view"
        printf '<row><event-time id="%d" fmt="00:01.600.000">%d</event-time><thread ref="2"/><sentinel/><kdebug-class ref="6"/><kdebug-subclass ref="7"/><kdebug-code ref="8"/><kdebug-func ref="16"/><kdebug-arg ref="10"/></row>\n' \
            $(( view * 3 + 102 )) $(( 1600000500 + view * 1000 ))
    done
    echo '</node></trace-query-result>'
} > "$wide_fixture/kdebug.xml"
{
    # Through the module's name, the first in the table.
    sed -n '1,3p' "$trace_fixture/kdebug-strings.xml"
    for (( view = 1; view <= 4000; view++ )); do
        printf '<row><event-time ref="1"/><raw-string id="%d" fmt="WideView%04d">WideView%04d</raw-string><kdebug-string id="%d" fmt="0x%x">%d</kdebug-string></row>\n' \
            $(( view * 2 + 100 )) "$view" "$view" $(( view * 2 + 101 )) "$view" "$view"
    done
    echo '</node></trace-query-result>'
} > "$wide_fixture/kdebug-strings.xml"
STUB_TRACE_DIR="$wide_fixture" \
    run_script "render-trace prints the head of a table longer than a pipe holds, and passes" \
        "$render_trace" --report "$wide_fixture/run"
summary="$(printf '%s\n' "$output" | sed -n '/^## Every test, by view/,$p')"
if expect_status 0 \
    && expect_contains "$(cat "$wide_fixture/run/report.md" 2>/dev/null || true)" "| WideView4000 | 1 |" "the report" \
    && expect_contains "$summary" "| View | Bodies | ms |" "the summary printed"; then
    if [[ "$(printf '%s\n' "$summary" | wc -l | tr -d ' ')" == 24 ]]; then
        pass
    else
        fail "the summary is not the heading and 23 lines of the table" "$summary"
    fi
fi

# Each table reaches the report through a pipe as `xctrace` writes it, so a
# failed export arrives as a table that ends before it began. The report
# still names the table and passes on what the tool said.
STUB_TRACE_DIR="$trace_fixture" STUB_TRACE_EXPORT_FAIL=kdebug \
    run_script "render-trace names the export that failed and what the tool said" \
        "$render_trace" --report "$filtered_run"
if expect_status 1 \
    && expect_contains "$output" "export of kdebug" "the error" \
    && expect_contains "$output" "Export failed: the stand-in table could not be read" "the error" \
    && expect_absent "$output" "Report:" "the output"; then
    pass
fi

# The report reads each table by its schema's name, and an export gives every
# table of that name, so the package has to ask for each the report reads, and
# for each once: a second would have every event counted twice.
current="the render-trace instrument records each table the report reads, once"
instrument_package="$repository_root/Scripts/lib/render-trace.instrpkg"
recorded_tables="$(sed -n 's:.*<schema-ref>\(.*\)</schema-ref>.*:\1:p' "$instrument_package" | sort)"
read_tables="$(sed -n 's/.*Export("\([a-z-]*\)", of:.*/\1/p' "$repository_root/Scripts/lib/render-trace-report.swift" | sort)"
if ! xmllint --noout "$instrument_package" 2>/dev/null; then
    fail "the package is not well-formed XML"
elif [[ -n "$read_tables" && "$recorded_tables" == "$read_tables" ]]; then
    pass
else
    fail "the package and the report disagree on the tables" "$(diff <(printf '%s\n' "$read_tables") <(printf '%s\n' "$recorded_tables") || true)"
fi

run_script "render-trace refuses to run without being told what to run" \
    "$render_trace" --device "iPhone 17 Pro"
if expect_status 2 \
    && expect_contains "$output" "Name what to run" "the error" \
    && expect_absent "$calls" "xctrace" "the recorded calls"; then
    pass
fi

run_script "render-trace --report refuses a test selection it would ignore" \
    "$render_trace" --report "$trace_run" --test testOne
if expect_status 2 && expect_contains "$output" "does not take a test selection" "the error"; then
    pass
fi

run_script "render-trace --report refuses a directory that holds no recording" \
    "$render_trace" --report "$work"
if expect_status 2 && expect_contains "$output" "holds no render.trace and run.xcresult" "the error"; then
    pass
fi

run_script "render-trace refuses a baseline that is not there" \
    "$render_trace" --report "$trace_run" --baseline "$work/no-such.tsv"
if expect_status 2 && expect_contains "$output" "No baseline at" "the error"; then
    pass
fi

# A second recording on a machine fails to start, but only after posting the
# notice the script waits for, so a process that reads as a recording, here a
# stand-in, is refused before anything runs.
(exec -a "xctrace record --stand-in" sleep 60) &
stand_in=$!
STUB_DEVICES="$work/devices-two-booted.txt" \
    run_script "render-trace refuses to start while another recording holds the machine" \
        "$render_trace" --test "$recording_test" --device "iPhone 17 Pro" --output "$work/second-recording"
kill "$stand_in" 2>/dev/null || true
wait "$stand_in" 2>/dev/null || true
if expect_status 1 \
    && expect_contains "$output" "Another Instruments recording is running" "the error" \
    && expect_absent "$calls" "xcodebuild" "the recorded calls"; then
    pass
fi

# Setting the log to keep SwiftUI's signposts rewrites the rest of what it was
# told about SwiftUI, so whatever was there is put back as it was, here by a
# recording that never starts.
simulator_home="$work/simulator-home"
log_settings="$simulator_home/Library/Preferences/Logging/Subsystems/com.apple.SwiftUI.plist"
mkdir -p "$(dirname "$log_settings")"
printf 'level debug, oversize messages on\n' > "$log_settings"
cp "$log_settings" "$work/log-settings-before"
STUB_DEVICES="$work/devices-two-booted.txt" STUB_SIMULATOR_HOME="$simulator_home" STUB_NO_RECORDING=1 \
    run_script "render-trace puts the simulator's own SwiftUI log settings back" \
        "$render_trace" --test "$recording_test" --device "iPhone 17 Pro" --output "$work/log-settings-kept"
if expect_status 1 \
    && expect_contains "$output" "Instruments stopped before it began recording" "the error" \
    && expect_contains "$calls" "log config --subsystem com.apple.SwiftUI --mode signpost-persisted:on" "the recorded calls"; then
    if cmp -s "$log_settings" "$work/log-settings-before"; then
        pass
    else
        fail "the settings are not what they were" "$(cat "$log_settings" 2>&1 || true)"
    fi
fi
rm -f "$log_settings"
STUB_DEVICES="$work/devices-two-booted.txt" STUB_SIMULATOR_HOME="$simulator_home" STUB_NO_RECORDING=1 \
    run_script "render-trace leaves no SwiftUI log settings on a simulator that had none" \
        "$render_trace" --test "$recording_test" --device "iPhone 17 Pro" --output "$work/log-settings-none"
if expect_status 1 \
    && expect_contains "$calls" "log config --subsystem com.apple.SwiftUI --mode signpost-persisted:on" "the recorded calls"; then
    if [[ ! -e "$log_settings" ]]; then
        pass
    else
        fail "the recording left its settings behind" "$(cat "$log_settings")"
    fi
fi

# An earlier run's directory is refused before Instruments is started.
STUB_DEVICES="$work/devices-two-booted.txt" \
    run_script "render-trace refuses an output that already holds a recording" \
        "$render_trace" --test "$recording_test" --device "iPhone 17 Pro" --output "$trace_run"
if expect_status 2 \
    && expect_contains "$output" "already holds a recording" "the error" \
    && expect_absent "$calls" "xctrace record" "the recorded calls" \
    && expect_absent "$calls" "xcodebuild" "the recorded calls"; then
    pass
fi
