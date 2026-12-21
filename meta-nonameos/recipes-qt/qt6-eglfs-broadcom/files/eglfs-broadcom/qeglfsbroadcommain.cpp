// Copyright (C) 2016 The Qt Company Ltd.
// Copyright (C) 2021 OpenPLi (eglfs_libvupl for Qt 5), 2026 NoNameOS (Qt 6 port)
// SPDX-License-Identifier: LGPL-3.0-only

#include "qeglfsbroadcomintegration.h"

QT_BEGIN_NAMESPACE

class QEglFSBroadcomIntegrationPlugin : public QEglFSDeviceIntegrationPlugin
{
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QEglFSDeviceIntegrationFactoryInterface_iid FILE "eglfs_broadcom.json")

public:
    QEglFSDeviceIntegration *create() override { return new QEglFSBroadcomIntegration; }
};

QT_END_NAMESPACE

#include "qeglfsbroadcommain.moc"
