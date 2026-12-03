# M1.0 probe: build Hello.app with pb_makefiles/app.make, without a nib.
# Written in the form that Project Builder writes for PB.project.
NAME = Hello
PROJECTVERSION = 2.8
PROJECT_TYPE = Application
LANGUAGE = English
OTHERSRCS = Makefile
OTHERLINKED = hello.m
OTHERLINKEDOFILES = hello.o
MAKEFILEDIR = $(NEXT_ROOT)/NextDeveloper/Makefiles/pb_makefiles
CODE_GEN_STYLE = DYNAMIC
MAKEFILE = app.make
NEXTSTEP_INSTALLDIR = /LocalApps
LIBS =
DEBUG_LIBS = $(LIBS)
PROF_LIBS = $(LIBS)
FRAMEWORKS = -framework AppKit -framework Foundation
# Workspace refuses a wrapper whose executable has no __ICON,app section
# ("Cannot exec ...: (not a valid program)"). Use the stock application icon.
ICONSECTIONS = -sectcreate __ICON app /usr/lib/NextStep/Workspace.app/application.tiff
NEXTSTEP_OBJCPLUS_COMPILER = /usr/bin/cc
include $(MAKEFILEDIR)/platform.make
-include Makefile.preamble
include $(MAKEFILEDIR)/$(MAKEFILE)
-include Makefile.postamble
-include Makefile.dependencies
