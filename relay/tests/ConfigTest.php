<?php

declare(strict_types=1);

namespace Ferry\Relay\Tests;

use PHPUnit\Framework\TestCase;

final class ConfigTest extends TestCase
{
    protected function tearDown(): void
    {
        putenv('FERRY_RELAY_TOPIC');
    }

    public function testTopicDefaultsToFerry(): void
    {
        putenv('FERRY_RELAY_TOPIC');
        $this->assertSame('fi.feature.ferry', (require __DIR__ . '/../config.php')['topic']);
    }

    public function testTopicComesFromEnvironment(): void
    {
        putenv('FERRY_RELAY_TOPIC=example.other.app');
        $this->assertSame('example.other.app', (require __DIR__ . '/../config.php')['topic']);
    }
}
